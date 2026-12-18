#!/bin/bash
# Movie Tracker update 5: note + tags while adding an item
#  - 📝 next to the Add field opens Note (0/50) and Tags (0/3) fields
#  - #tags typed in the title field still work; both are combined
# Run from the project root:  bash apply-update-5.sh
set -e

if [ ! -f package.json ] || [ ! -d app ]; then
  echo "❌ Run this from the project root (the folder with package.json and app/)."
  exit 1
fi
if [ ! -f lib/tags.ts ]; then
  echo "❌ Run apply-update-4.sh (tags) first."
  exit 1
fi
if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
  echo "⚠️  You have uncommitted changes. Commit first so you can undo this update with git."
  read -r -p "Continue anyway? [y/N] " answer
  [ "$answer" = "y" ] || [ "$answer" = "Y" ] || exit 1
fi

echo "📝 Writing files..."

cat > "lib/useGroup.ts" <<'__END_OF_FILE__'
"use client";
import { useCallback, useEffect, useMemo, useState } from "react";
import { supabase } from "@/lib/supabase";
import { useDialogs } from "@/components/Dialogs";
import { DATA_CHANGED, useUndo } from "@/components/Undo";
import { isDuplicate } from "@/lib/duplicates";
import { sortItems } from "@/lib/sortItems";
import { cleanTag, splitTags } from "@/lib/tags";
import { COLORS } from "@/helpers/colors";
import { NOTE_MAX, TAG_MAX, type Group, type Item, type Section, type Tag } from "@/lib/types";

type LoadResult =
  | { kind: "ready"; group: Group; sections: Section[]; items: Item[]; tags: Tag[] }
  | { kind: "missing" }
  | { kind: "error"; message: string };

/** Reads a group with its sections, items (+ their tag ids) and tags. */
async function fetchGroup(groupId: string): Promise<LoadResult> {
  const { data: group, error } = await supabase.from("groups").select("*").eq("id", groupId).maybeSingle();
  if (error || !group) return { kind: "missing" }; // wrong id in the URL, or the group was deleted

  const { data: sections, error: e1 } = await supabase
    .from("sections").select("*").eq("group_id", groupId).order("position");
  if (e1) return { kind: "error", message: e1.message };

  const { data: tags, error: e2 } = await supabase
    .from("tags").select("*").eq("group_id", groupId).order("name");
  if (e2) return { kind: "error", message: e2.message };

  let items: Item[] = [];
  if (sections.length > 0) {
    // "item_tags(tag_id)" = also give me the rows of item_tags that point to each item
    const { data, error: e3 } = await supabase
      .from("items").select("*, item_tags(tag_id)").in("section_id", sections.map((s) => s.id));
    if (e3) return { kind: "error", message: e3.message };
    items = data.map(({ item_tags, ...row }) => ({
      ...row,
      tag_ids: (item_tags as { tag_id: string }[]).map((t) => t.tag_id),
    }));
  }
  return { kind: "ready", group, sections, items, tags };
}

/** An item as a database row (without our extra tag_ids field). */
function toRow(item: Item) {
  const { tag_ids: _tagIds, ...row } = item; // eslint-disable-line @typescript-eslint/no-unused-vars
  return row;
}

/** The item_tags rows for some items (used to restore tags on undo). */
function tagLinks(items: Item[]) {
  return items.flatMap((i) => i.tag_ids.map((tag_id) => ({ item_id: i.id, tag_id })));
}

type SectionPatch = Partial<Pick<Section, "name" | "color" | "sort" | "position">>;

const maxPosition = (list: { position: number }[]) =>
  list.reduce((max, x) => Math.max(max, x.position), 0);

/**
 * Everything about one group: its data plus all actions.
 * Both the grid page and the section page use this, so the logic lives in one place.
 */
export function useGroup(groupId: string) {
  const ask = useDialogs();
  const offerUndo = useUndo();

  const [group, setGroup] = useState<Group | null>(null);
  const [sections, setSections] = useState<Section[]>([]);
  const [items, setItems] = useState<Item[]>([]);
  const [tags, setTags] = useState<Tag[]>([]);
  const [status, setStatus] = useState<"loading" | "ready" | "missing">("loading");
  const [moving, setMoving] = useState<Item | null>(null);
  const [dupe, setDupe] = useState<{ original: Item; added: Item } | null>(null);
  const [editing, setEditing] = useState<Item | null>(null);   // item open in the Edit dialog
  const [managingTags, setManagingTags] = useState(false);      // ⚙ Tags dialog open

  // fetching and putting into state are separate: React's rules want setState
  // only in callbacks (.then), not directly in an effect
  const load = useCallback(() =>
    fetchGroup(groupId).then((r) => {
      if (r.kind === "error") return alert(r.message);
      if (r.kind === "missing") return setStatus("missing");
      setGroup(r.group);
      setSections(r.sections);
      setItems(r.items);
      setTags(r.tags);
      setStatus("ready");
    }), [groupId]);

  useEffect(() => {
    load();
    // reload when an undo happened somewhere
    window.addEventListener(DATA_CHANGED, load);
    return () => window.removeEventListener(DATA_CHANGED, load);
  }, [load]);

  const tagsById = useMemo(() => new Map(tags.map((t) => [t.id, t])), [tags]);

  // ---------- reading ----------

  /** A section's items in the order you see them (its own sort mode). */
  function itemsIn(sectionId: string) {
    const section = sections.find((s) => s.id === sectionId);
    return sortItems(items.filter((i) => i.section_id === sectionId), section?.sort ?? "custom");
  }

  function sectionOf(item: Item) {
    return sections.find((s) => s.id === item.section_id);
  }

  /** The item's tags, A–Z. */
  function tagsOf(item: Item) {
    return item.tag_ids
      .map((id) => tagsById.get(id))
      .filter((t): t is Tag => t !== undefined)
      .sort((a, b) => a.name.localeCompare(b.name));
  }

  // ---------- sections ----------

  async function addSection(rawName: string) {
    const name = rawName.trim();
    if (!name) return;
    const { error } = await supabase.from("sections").insert({
      name,
      group_id: groupId,
      position: maxPosition(sections) + 1,
      color: COLORS[sections.length % COLORS.length],
    });
    if (error) return alert(error.message);
    load();
  }

  /** Changes name / colour / sort / position. Updates the screen first, then the database. */
  async function updateSection(section: Section, patch: SectionPatch) {
    setSections((prev) =>
      prev.map((s) => (s.id === section.id ? { ...s, ...patch } : s))
          .sort((a, b) => a.position - b.position));
    const { error } = await supabase.from("sections").update(patch).eq("id", section.id);
    if (error) {
      alert(error.message);
      load(); // put the screen back to what the database really has
    }
  }

  async function renameSection(section: Section) {
    const name = (await ask.prompt("Rename section", section.name))?.trim();
    if (name && name !== section.name) updateSection(section, { name });
  }

  /** Returns true if it was deleted. The caller navigates away, so no reload here. */
  async function removeSection(section: Section) {
    const sectionItems = items.filter((i) => i.section_id === section.id);
    const ok = await ask.confirm(
      `Delete “${section.name}” and its ${sectionItems.length} item(s)?`, { danger: true });
    if (!ok) return false;

    const { error } = await supabase.from("sections").delete().eq("id", section.id);
    if (error) {
      alert(error.message);
      return false;
    }
    offerUndo(`Deleted “${section.name}”`, async () => {
      const { error } = await supabase.from("sections").insert(section);
      if (error) return alert(error.message);
      if (sectionItems.length > 0) {
        const { error: e2 } = await supabase.from("items").insert(sectionItems.map(toRow));
        if (e2) return alert(e2.message);
        const links = tagLinks(sectionItems);
        if (links.length > 0) await supabase.from("item_tags").insert(links);
      }
    });
    return true;
  }

  /** Drag & drop: put `fromId` where `toId` is. Only the moved section gets a new position. */
  function reorderSections(fromId: string, toId: string) {
    const from = sections.findIndex((s) => s.id === fromId);
    const to = sections.findIndex((s) => s.id === toId);
    if (from < 0 || to < 0 || from === to) return;

    const next = [...sections];
    const [moved] = next.splice(from, 1);
    next.splice(to, 0, moved);

    // halfway between the new neighbours, same trick as with items
    const before = next[to - 1];
    const after = next[to + 1];
    const position =
      before && after ? (before.position + after.position) / 2
      : before ? before.position + 1
      : after ? after.position - 1
      : 0;

    updateSection(moved, { position });
  }

  // ---------- tags ----------

  /** Returns tag ids for these names, creating the missing tags (next palette colour). */
  async function ensureTags(names: string[]): Promise<string[] | null> {
    const byName = new Map(tags.map((t) => [t.name, t.id]));
    const missing = names.filter((n) => !byName.has(n));
    if (missing.length > 0) {
      const { data, error } = await supabase
        .from("tags")
        .insert(missing.map((name, i) => ({
          name, group_id: groupId, color: COLORS[(tags.length + i) % COLORS.length],
        })))
        .select("*");
      if (error) {
        alert(error.message);
        return null;
      }
      data.forEach((t) => byName.set(t.name, t.id));
    }
    return names.map((n) => byName.get(n)!);
  }

  /** Replaces an item's tags with exactly these. */
  async function setItemTags(itemId: string, tagIds: string[]) {
    const { error } = await supabase.from("item_tags").delete().eq("item_id", itemId);
    if (error) return alert(error.message);
    if (tagIds.length > 0) {
      const { error: e2 } = await supabase
        .from("item_tags").insert(tagIds.map((tag_id) => ({ item_id: itemId, tag_id })));
      if (e2) alert(e2.message);
    }
  }

  /** Colour or name change; applies to every item with this tag (they only store the tag's id). */
  async function updateTag(tag: Tag, patch: Partial<Pick<Tag, "name" | "color">>) {
    if (patch.name !== undefined) {
      const name = cleanTag(patch.name);
      if (!name || name === tag.name) return "";
      if (tags.some((t) => t.id !== tag.id && t.name === name)) return `#${name} already exists`;
      patch = { ...patch, name };
    }
    setTags((prev) => prev.map((t) => (t.id === tag.id ? { ...t, ...patch } : t)));
    const { error } = await supabase.from("tags").update(patch).eq("id", tag.id);
    if (error) {
      load();
      return error.message;
    }
    return "";
  }

  async function deleteTag(tag: Tag) {
    const tagged = items.filter((i) => i.tag_ids.includes(tag.id));
    const { error } = await supabase.from("tags").delete().eq("id", tag.id);
    if (error) return alert(error.message);
    offerUndo(`Deleted #${tag.name}`, async () => {
      const { error } = await supabase.from("tags").insert(tag);
      if (error) return alert(error.message);
      if (tagged.length > 0) {
        await supabase.from("item_tags").insert(tagged.map((i) => ({ item_id: i.id, tag_id: tag.id })));
      }
    });
    load();
  }

  /** Asks before cutting tags down to the limit. Returns the tags to use, or null = cancel. */
  async function limitTags(names: string[]) {
    if (names.length <= TAG_MAX) return names;
    const kept = names.slice(0, TAG_MAX);
    const ok = await ask.confirm(
      `An item can have max ${TAG_MAX} tags. Continue with ${kept.map((t) => `#${t}`).join(" ")}?`);
    return ok ? kept : null;
  }

  // ---------- items ----------

  /**
   * "Drive 2011 #thriller" → item "Drive 2011" with tag #thriller. Returns true when added.
   * Optional note and extra tags come from the expanded Add form.
   */
  async function addItem(sectionId: string, input: string, rawNote = "", rawTags = "") {
    const { text: title, tags: inlineTags } = splitTags(input);
    if (!title) return false;
    const tagNames = [...new Set([...inlineTags, ...splitTags(rawTags).tags])]; // both fields, no doubles
    const note = rawNote.trim().slice(0, NOTE_MAX) || null;
    const useTags = await limitTags(tagNames);
    if (!useTags) return false;

    // the first matching item, in the order you see things on screen
    const ordered = sections.flatMap((s) => itemsIn(s.id));
    const original = ordered.find((i) => isDuplicate(i.title, title));

    let targetSection = sectionId;
    let position = maxPosition(items.filter((i) => i.section_id === sectionId)) + 1;

    if (original) {
      targetSection = original.section_id;
      const byPosition = sortItems(items.filter((i) => i.section_id === original.section_id), "custom");
      const next = byPosition[byPosition.indexOf(original) + 1];
      position = next ? (original.position + next.position) / 2 : original.position + 1;
    }

    const { data, error } = await supabase
      .from("items")
      .insert({ title, note, section_id: targetSection, position, duplicate_of: original?.id ?? null })
      .select("*")
      .single();
    if (error) {
      alert(error.message);
      return false;
    }

    if (useTags.length > 0) {
      const tagIds = await ensureTags(useTags);
      if (tagIds) await setItemTags(data.id, tagIds);
    }

    if (original) setDupe({ original, added: { ...data, tag_ids: [] } });
    load();
    return true;
  }

  /** Saves the Edit dialog. The dialog itself warns about duplicate titles. */
  async function saveItem(item: Item, rawTitle: string, rawNote: string, rawTags: string) {
    const title = rawTitle.trim();
    const note = rawNote.trim().slice(0, NOTE_MAX) || null; // empty note → null
    if (!title) return;
    const tagNames = await limitTags(splitTags(rawTags).tags);
    if (!tagNames) return;
    setEditing(null);

    const oldNames = tagsOf(item).map((t) => t.name);
    const tagsChanged = [...tagNames].sort().join() !== [...oldNames].sort().join();
    if (title === item.title && note === item.note && !tagsChanged) return; // nothing changed

    const { error } = await supabase.from("items").update({ title, note }).eq("id", item.id);
    if (error) return alert(error.message);
    if (tagsChanged) {
      const tagIds = await ensureTags(tagNames);
      if (tagIds) await setItemTags(item.id, tagIds);
    }

    offerUndo(`Edited “${title}”`, async () => {
      const { error } = await supabase
        .from("items").update({ title: item.title, note: item.note }).eq("id", item.id);
      if (error) return alert(error.message);
      if (tagsChanged) await setItemTags(item.id, item.tag_ids);
    });
    load();
  }

  async function deleteItem(item: Item) {
    const { error } = await supabase.from("items").delete().eq("id", item.id);
    if (error) return alert(error.message);
    setDupe(null);
    offerUndo(`Deleted “${item.title}”`, async () => {
      const { error } = await supabase.from("items").insert(toRow(item)); // same id, same position
      if (error) return alert(error.message);
      if (item.tag_ids.length > 0) await supabase.from("item_tags").insert(tagLinks([item]));
    });
    load();
  }

  async function moveItem(item: Item, targetId: string) {
    const position = maxPosition(items.filter((i) => i.section_id === targetId)) + 1;
    const { error } = await supabase
      .from("items").update({ section_id: targetId, position }).eq("id", item.id);
    if (error) return alert(error.message);
    setMoving(null);
    const target = sections.find((s) => s.id === targetId);
    offerUndo(`Moved to ${target?.name ?? "another section"}`, async () => {
      const { error } = await supabase
        .from("items").update({ section_id: item.section_id, position: item.position }).eq("id", item.id);
      if (error) alert(error.message);
    });
    load();
  }

  function onTick(item: Item) {
    const others = sections.filter((s) => s.id !== item.section_id);
    if (others.length === 0) return;
    if (others.length === 1) return moveItem(item, others[0].id);
    setMoving(item);
  }

  return {
    status, group, sections, items, tags, tagsById, moving, dupe, editing, managingTags,
    itemsIn, sectionOf, tagsOf,
    addSection, updateSection, renameSection, removeSection, reorderSections,
    updateTag, deleteTag,
    addItem, saveItem, deleteItem, moveItem, onTick,
    setMoving, setDupe, setEditing, setManagingTags,
  };
}

export type GroupData = ReturnType<typeof useGroup>;
__END_OF_FILE__
echo "   ✓ lib/useGroup.ts"

cat > "components/AddItemForm.tsx" <<'__END_OF_FILE__'
"use client";
import { useState } from "react";
import HashtagInput from "@/components/HashtagInput";
import { splitTags } from "@/lib/tags";
import { NOTE_MAX, TAG_MAX } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

/** Title field (+ inline #tags). 📝 opens Note and Tags fields for the same item. */
export default function AddItemForm({ g, sectionId }: { g: GroupData; sectionId: string }) {
  const [title, setTitle] = useState("");
  const [note, setNote] = useState("");
  const [tags, setTags] = useState("");
  const [more, setMore] = useState(false);

  const tagCount = new Set([...splitTags(title).tags, ...splitTags(tags).tags]).size;

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    // only clear the fields if it was really added (e.g. not cancelled at "too many tags")
    if (await g.addItem(sectionId, title, note, tags)) {
      setTitle("");
      setNote("");
      setTags("");
    }
  }

  return (
    // grid: [title | 📝 | +] on the first row; note + tags sit in the same column as the title
    <form onSubmit={submit} className="mb-3 grid grid-cols-[1fr_auto_auto] gap-2">
        <HashtagInput placeholder="Add… e.g. Drive 2011 #thriller" value={title}
          onChange={setTitle} tags={g.tags} className="field" />
        <button type="button" onClick={() => setMore(!more)} aria-expanded={more} aria-label="Note and tags"
          className={`icon-btn rounded-xl border ${more ? "bg-surface opacity-100" : ""}`}>📝</button>
        <button className="btn btn-primary" aria-label="Add item">+</button>

      {more && (
        <div className="col-start-1 flex flex-col gap-2">
          <div>
            <div className="mb-1 flex justify-between px-1 text-sm text-muted">
              <label htmlFor="add-note">Note</label>
              <span aria-live="polite">{note.length}/{NOTE_MAX}</span>
            </div>
            <input id="add-note" value={note} maxLength={NOTE_MAX} placeholder="e.g. watch with subtitles"
              onChange={(e) => setNote(e.target.value)} className="field" />
          </div>
          <div>
            <div className="mb-1 flex justify-between px-1 text-sm text-muted">
              <label htmlFor="add-tags">Tags</label>
              <span aria-live="polite" className={tagCount > TAG_MAX ? "font-bold text-fg" : ""}>
                {tagCount}/{TAG_MAX}
              </span>
            </div>
            <HashtagInput id="add-tags" value={tags} onChange={setTags} tags={g.tags}
              placeholder="#thriller #2010s" autoCapitalize="none" className="field" />
          </div>
        </div>
      )}
    </form>
  );
}
__END_OF_FILE__
echo "   ✓ components/AddItemForm.tsx"

cat > "app/g/[groupId]/s/[sectionId]/page.tsx" <<'__END_OF_FILE__'
"use client";
import Link from "next/link";
import { useParams, useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { useGroup } from "@/lib/useGroup";
import { COLORS } from "@/helpers/colors";
import ItemRow from "@/components/ItemRow";
import SortMenu from "@/components/SortMenu";
import HashtagInput from "@/components/HashtagInput";
import TagBar from "@/components/TagBar";
import AddItemForm from "@/components/AddItemForm";
import SearchResults from "@/components/SearchResults";
import GroupDialogs from "@/components/GroupDialogs";
import NotFound from "@/components/NotFound";
import { flashItem } from "@/lib/flash";
import type { Item } from "@/lib/types";

/** /g/<groupId>/s/<sectionId> — one section's items */
export default function SectionPage() {
  const { groupId, sectionId } = useParams<{ groupId: string; sectionId: string }>();
  const router = useRouter();
  const g = useGroup(groupId);
  const [query, setQuery] = useState("");
  const [showColors, setShowColors] = useState(false);

  // arrived from a search with ?item=<id> → once the list is on screen, jump to that item
  const ready = g.status === "ready";
  useEffect(() => {
    if (!ready) return;
    const id = new URLSearchParams(window.location.search).get("item");
    if (!id) return;
    requestAnimationFrame(() => flashItem(id));
    window.history.replaceState(null, "", window.location.pathname); // a reload won't jump again
  }, [ready]);

  if (g.status === "loading") return null;
  const section = g.sections.find((s) => s.id === sectionId);
  if (g.status === "missing" || !section) return <NotFound />;

  const list = g.itemsIn(section.id);

  function goTo(item: Item) {
    if (item.section_id === section?.id) {
      setQuery("");                              // close the search, show the full list…
      setTimeout(() => flashItem(item.id), 0);   // …then jump once it's rendered
    } else {
      router.push(`/g/${groupId}/s/${item.section_id}?item=${item.id}`);
    }
  }

  async function deleteSection() {
    // replace (not push) so Back doesn't lead to the deleted section
    if (section && (await g.removeSection(section))) router.replace(`/g/${groupId}`);
  }

  return (
    // the whole page is tinted with the section's colour
    <div className="section-card min-h-screen" style={{ "--section": section.color } as React.CSSProperties}>
      <main className="mx-auto max-w-xl px-4 pb-28">
        <header className="section-card sticky top-0 z-20 -mx-4 mb-4 px-4 pt-4 pb-3">
          <div className="mb-3 flex items-center gap-1">
            <Link href={`/g/${groupId}`} className="icon-btn" aria-label={`Back to ${g.group?.name}`}>←</Link>
            <button onClick={() => setShowColors(!showColors)} className="icon-btn opacity-100" aria-label="Change colour">
              <span className="h-5 w-5 rounded-full border" style={{ backgroundColor: section.color }} />
            </button>
            <h1 className="flex-1 truncate text-2xl font-bold">{section.name}</h1>
            <button onClick={() => g.renameSection(section)} className="icon-btn" aria-label="Rename section">✏️</button>
            <button onClick={deleteSection} className="icon-btn" aria-label="Delete section">🗑️</button>
          </div>

          {showColors && (
            <div className="mb-3 flex flex-wrap gap-2">
              {COLORS.map((c) => (
                <button key={c} aria-label={`Colour ${c}`}
                  onClick={() => { g.updateSection(section, { color: c }); setShowColors(false); }}
                  className={`h-8 w-8 rounded-full border ${c === section.color ? "ring-2 ring-fg ring-offset-2 ring-offset-bg" : ""}`}
                  style={{ backgroundColor: c }} />
              ))}
            </div>
          )}

          <div className="flex gap-2">
            <HashtagInput type="search" placeholder="Search… (# for tags)" value={query}
              onChange={setQuery} tags={g.tags} autoCapitalize="none" className="field" />
            <SortMenu value={section.sort} onChange={(sort) => g.updateSection(section, { sort })} />
          </div>
          <TagBar g={g} query={query} setQuery={setQuery} />
        </header>

        {query.trim() ? (
          <SearchResults g={g} query={query} currentSectionId={section.id} onGoTo={goTo} />
        ) : (
          <>
            <AddItemForm g={g} sectionId={section.id} />

            <p className="mb-1 px-2 text-sm text-muted">{list.length} {list.length === 1 ? "item" : "items"}</p>
            <ul className="flex flex-col">
              {list.map((item) => <ItemRow key={item.id} g={g} item={item} />)}
            </ul>
          </>
        )}

        <GroupDialogs g={g} />
      </main>
    </div>
  );
}
__END_OF_FILE__
echo "   ✓ app/g/[groupId]/s/[sectionId]/page.tsx"

echo "🔍 Checking that everything compiles..."
npx tsc --noEmit && echo "   ✓ no TypeScript errors"
echo ""
echo "✅ Done (no database changes this time). npm run dev → test it → git add -A && git commit && git push"
