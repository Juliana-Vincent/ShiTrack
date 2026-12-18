#!/bin/bash
# Movie Tracker update 4: tags
#  - up to 3 #tags per item, each tag has its own colour (same on every item)
#  - tag bar under the search, "#" in the search = search by tags, suggestions while typing
#  - "Drive 2011 #thriller" in the Add field adds the tags right away
#  - ⚙ Tags: change colour, rename, delete
#  - checkbox aligned with the first line of the title
# Run from the project root:  bash apply-update-4.sh
set -e

if [ ! -f package.json ] || [ ! -d app ]; then
  echo "❌ Run this from the project root (the folder with package.json and app/)."
  exit 1
fi
if [ ! -f lib/flash.ts ]; then
  echo "❌ Run the earlier updates first."
  exit 1
fi
if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
  echo "⚠️  You have uncommitted changes. Commit first so you can undo this update with git."
  read -r -p "Continue anyway? [y/N] " answer
  [ "$answer" = "y" ] || [ "$answer" = "Y" ] || exit 1
fi

echo "📝 Writing files..."

cat > "lib/types.ts" <<'__END_OF_FILE__'
export type SortMode = "custom" | "az" | "oldest" | "newest";

export type Group = { id: string; name: string; position: number };

export type Section = {
  id: string;
  group_id: string;
  name: string;
  color: string;
  position: number;
  sort: SortMode;
};

export type Item = {
  id: string;
  section_id: string;
  title: string;
  position: number;
  created_at: string;
  duplicate_of: string | null; // id of the item this one duplicates
  note: string | null;
  tag_ids: string[];            // not a column: filled from the item_tags table when loading
};

export type Tag = {
  id: string;
  group_id: string;
  name: string;  // stored without "#", lowercase
  color: string;
};

/** Max note length (the database checks the same limit). */
export const NOTE_MAX = 50;

/** Max tags per item. */
export const TAG_MAX = 3;
__END_OF_FILE__
echo "   ✓ lib/types.ts"

cat > "lib/tags.ts" <<'__END_OF_FILE__'
import { normalize } from "@/lib/duplicates";
import type { Item, Tag } from "@/lib/types";

/** "#Sci Fi!" → "scifi". Lowercase letters, numbers, - and _ only, max 30 characters. */
export function cleanTag(raw: string) {
  return raw.replace(/^#+/, "").toLowerCase().replace(/[^\p{L}\p{N}_-]/gu, "").slice(0, 30);
}

/** "Drive 2011 #thriller #Neon" → { text: "Drive 2011", tags: ["thriller", "neon"] } */
export function splitTags(input: string) {
  const tags: string[] = [];
  const text = input
    .replace(/(^|\s)#([^\s#]*)/g, (_match, space: string, word: string) => {
      const tag = cleanTag(word);
      if (tag && !tags.includes(tag)) tags.push(tag);
      return space;
    })
    .replace(/\s+/g, " ")
    .trim();
  return { text, tags };
}

/**
 * Search rules:
 *  - every "#word" must match the start of one of the item's tags (#hor → #horror), AND
 *  - normal words must appear in the title or the note.
 */
export function itemMatches(item: Item, query: string, tagsById: Map<string, Tag>) {
  const { text, tags } = splitTags(query);
  const itemTagNames = item.tag_ids.map((id) => normalize(tagsById.get(id)?.name ?? ""));
  const tagsOk = tags.every((t) => itemTagNames.some((name) => name.startsWith(normalize(t))));
  const q = normalize(text);
  const textOk = !q || normalize(`${item.title} ${item.note ?? ""}`).includes(q);
  return tagsOk && textOk;
}
__END_OF_FILE__
echo "   ✓ lib/tags.ts"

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

  /** "Drive 2011 #thriller" → item "Drive 2011" with tag #thriller. Returns true when added. */
  async function addItem(sectionId: string, input: string) {
    const { text: title, tags: tagNames } = splitTags(input);
    if (!title) return false;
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
      .insert({ title, section_id: targetSection, position, duplicate_of: original?.id ?? null })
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

cat > "components/TagChip.tsx" <<'__END_OF_FILE__'
import type { Tag } from "@/lib/types";

/** A tag oval. Its colour lives on the tag itself, so every item with the tag looks the same. */
export default function TagChip({ tag, active = false, small = false }:
  { tag: Tag; active?: boolean; small?: boolean }) {
  return (
    <span
      className={`inline-flex items-center rounded-full border whitespace-nowrap ${
        small ? "px-2 text-xs leading-5" : "min-h-9 px-3 text-sm"} ${
        active ? "font-bold ring-2 ring-fg ring-offset-1 ring-offset-bg" : ""}`}
      style={{
        backgroundColor: `color-mix(in srgb, ${tag.color} var(--tint), var(--surface))`,
        borderColor: tag.color,
      }}>
      #{tag.name}
    </span>
  );
}
__END_OF_FILE__
echo "   ✓ components/TagChip.tsx"

cat > "components/HashtagInput.tsx" <<'__END_OF_FILE__'
"use client";
import { useState } from "react";
import TagChip from "@/components/TagChip";
import { normalize } from "@/lib/duplicates";
import { splitTags } from "@/lib/tags";
import type { Tag } from "@/lib/types";

type Props = Omit<React.InputHTMLAttributes<HTMLInputElement>, "value" | "onChange"> & {
  value: string;
  onChange: (value: string) => void;
  tags: Tag[];
};

/**
 * A normal input, plus: while you type "#something", existing tags that look
 * similar pop up underneath. Tapping one completes the word.
 */
export default function HashtagInput({ value, onChange, tags, className, ...rest }: Props) {
  const [focused, setFocused] = useState(false);

  // the "#word" being typed at the end of the text (null = not typing a tag)
  const typing = value.match(/(?:^|\s)#([^\s#]*)$/);
  const partial = typing ? normalize(typing[1]) : null;
  const alreadyUsed = splitTags(value.slice(0, typing?.index ?? value.length)).tags;

  const suggestions = focused && partial !== null
    ? tags
        .filter((t) => !alreadyUsed.includes(t.name))
        .filter((t) => normalize(t.name).includes(partial) && t.name !== partial)
        .slice(0, 8)
    : [];

  function pick(tag: Tag) {
    onChange(value.replace(/#[^\s#]*$/, `#${tag.name} `));
  }

  return (
    <div className="relative w-full">
      <input {...rest} value={value} autoComplete="off"
        onChange={(e) => onChange(e.target.value)}
        onFocus={() => setFocused(true)}
        // small delay so tapping a suggestion still works before the list disappears
        onBlur={() => setTimeout(() => setFocused(false), 150)}
        className={className} />

      {suggestions.length > 0 && (
        <ul className="absolute left-0 z-40 mt-2 flex max-w-full flex-wrap gap-2 rounded-xl border bg-surface p-2 shadow-xl">
          {suggestions.map((t) => (
            <li key={t.id}>
              <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => pick(t)}>
                <TagChip tag={t} />
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
__END_OF_FILE__
echo "   ✓ components/HashtagInput.tsx"

cat > "components/TagBar.tsx" <<'__END_OF_FILE__'
"use client";
import TagChip from "@/components/TagChip";
import { splitTags } from "@/lib/tags";
import type { GroupData } from "@/lib/useGroup";

/** All of the group's tags as ovals. Tap = add to / remove from the search. */
export default function TagBar({ g, query, setQuery }:
  { g: GroupData; query: string; setQuery: (q: string) => void }) {

  if (g.tags.length === 0) return null;
  const { text, tags: active } = splitTags(query);

  function toggle(name: string) {
    const next = active.includes(name) ? active.filter((t) => t !== name) : [...active, name];
    const q = [text, ...next.map((t) => `#${t}`)].filter(Boolean).join(" ");
    setQuery(q ? q + " " : "");
  }

  return (
    // scrolls sideways when there are many tags
    <div className="-mx-4 mt-2 flex gap-2 overflow-x-auto px-4 py-1.5 [scrollbar-width:none]">
      {g.tags.map((t) => (
        <button key={t.id} type="button" onClick={() => toggle(t.name)} aria-pressed={active.includes(t.name)}
          className="shrink-0">
          <TagChip tag={t} active={active.includes(t.name)} />
        </button>
      ))}
      <button type="button" onClick={() => g.setManagingTags(true)}
        className="inline-flex min-h-9 shrink-0 items-center rounded-full border border-dashed bg-surface px-3 text-sm">
        ⚙ Tags
      </button>
    </div>
  );
}
__END_OF_FILE__
echo "   ✓ components/TagBar.tsx"

cat > "components/GroupDialogs.tsx" <<'__END_OF_FILE__'
"use client";
import { useState } from "react";
import Modal from "@/components/Modal";
import TagChip from "@/components/TagChip";
import HashtagInput from "@/components/HashtagInput";
import { isDuplicate } from "@/lib/duplicates";
import { splitTags } from "@/lib/tags";
import { COLORS } from "@/helpers/colors";
import { NOTE_MAX, TAG_MAX, type Item, type Tag } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

/** The "move to…", "duplicate found", "edit" and "manage tags" dialogs, shared by both pages. */
export default function GroupDialogs({ g }: { g: GroupData }) {
  const { moving, dupe, editing } = g;

  return (
    <>
      {moving && (
        <Modal onClose={() => g.setMoving(null)}>
          <p className="mb-4 font-bold">Move “{moving.title}” to:</p>
          <div className="flex flex-col gap-2">
            {g.sections.filter((s) => s.id !== moving.section_id).map((s) => (
              <button key={s.id} onClick={() => g.moveItem(moving, s.id)}
                className="section-card btn border-l-4 text-left"
                style={{ "--section": s.color } as React.CSSProperties}>
                {s.name}
              </button>
            ))}
            <button onClick={() => g.setMoving(null)} className="btn">Cancel</button>
          </div>
        </Modal>
      )}

      {dupe && (
        <Modal onClose={() => g.setDupe(null)}>
          <p className="mb-4">
            There’s already such an entry: <b>“{dupe.original.title}”</b> in{" "}
            <b>{g.sectionOf(dupe.original)?.name}</b>. The new one was put right after it.
            Do you want to delete one of them?
          </p>
          <div className="flex flex-col gap-2">
            <button onClick={() => g.deleteItem(dupe.added)} className="btn btn-danger text-left">
              Delete new “{dupe.added.title}”
            </button>
            <button onClick={() => g.deleteItem(dupe.original)} className="btn btn-danger text-left">
              Delete old “{dupe.original.title}”
            </button>
            <button onClick={() => g.setDupe(null)} className="btn">Keep both</button>
          </div>
        </Modal>
      )}

      {/* key = item id → the form starts fresh for each item */}
      {editing && <EditItemDialog key={editing.id} g={g} item={editing} />}

      {g.managingTags && <ManageTagsDialog g={g} />}
    </>
  );
}

function EditItemDialog({ g, item }: { g: GroupData; item: Item }) {
  const [title, setTitle] = useState(item.title);
  const [note, setNote] = useState(item.note ?? "");
  const [tagText, setTagText] = useState(
    g.tagsOf(item).map((t) => `#${t.name}`).join(" ") + (item.tag_ids.length ? " " : ""));

  // live warning instead of a second popup on Save
  const clash = title.trim() !== "" && title.trim() !== item.title
    ? g.items.find((i) => i.id !== item.id && isDuplicate(i.title, title))
    : undefined;

  const tagNames = splitTags(tagText).tags;
  const tooMany = tagNames.length > TAG_MAX;

  return (
    <Modal onClose={() => g.setEditing(null)}>
      <form onSubmit={(e) => { e.preventDefault(); if (!tooMany) g.saveItem(item, title, note, tagText); }}>
        <p className="mb-4 font-bold">Edit</p>

        <label htmlFor="edit-title" className="mb-1 block text-sm text-muted">Title</label>
        <input id="edit-title" autoFocus required value={title}
          onChange={(e) => setTitle(e.target.value)} className="field" />
        {clash && (
          <p className="mt-1 text-sm">⚠️ There’s already “{clash.title}” in {g.sectionOf(clash)?.name}.</p>
        )}

        <div className="mt-4 mb-1 flex justify-between text-sm text-muted">
          <label htmlFor="edit-note">Note</label>
          <span aria-live="polite">{note.length}/{NOTE_MAX}</span>
        </div>
        <input id="edit-note" value={note} maxLength={NOTE_MAX} placeholder="e.g. watch with subtitles"
          onChange={(e) => setNote(e.target.value)} className="field" />

        <div className="mt-4 mb-1 flex justify-between text-sm text-muted">
          <label htmlFor="edit-tags">Tags</label>
          <span aria-live="polite" className={tooMany ? "font-bold text-fg" : ""}>
            {tagNames.length}/{TAG_MAX}{tooMany ? " — too many" : ""}
          </span>
        </div>
        <HashtagInput id="edit-tags" value={tagText} onChange={setTagText} tags={g.tags}
          placeholder="#thriller #2010s" autoCapitalize="none" className="field" />

        {/* preview: existing tags in their colour, new ones dashed */}
        {tagNames.length > 0 && (
          <div className="mt-2 flex flex-wrap gap-1">
            {tagNames.map((name) => {
              const existing = g.tags.find((t) => t.name === name);
              return existing
                ? <TagChip key={name} tag={existing} small />
                : <span key={name} className="rounded-full border border-dashed px-2 text-xs leading-5">#{name} · new</span>;
            })}
          </div>
        )}

        <div className="mt-5 flex justify-end gap-2">
          <button type="button" onClick={() => g.setEditing(null)} className="btn">Cancel</button>
          <button disabled={tooMany} className="btn btn-primary disabled:opacity-50">Save</button>
        </div>
      </form>
    </Modal>
  );
}

function ManageTagsDialog({ g }: { g: GroupData }) {
  return (
    <Modal onClose={() => g.setManagingTags(false)}>
      <p className="mb-1 font-bold">Tags</p>
      <p className="mb-4 text-sm text-muted">Colour and name apply to every item with the tag.</p>
      <ul className="-mx-1 flex max-h-[60vh] flex-col gap-1 overflow-y-auto px-1">
        {g.tags.map((t) => <ManageTagRow key={t.id} g={g} tag={t} />)}
      </ul>
      <button onClick={() => g.setManagingTags(false)} className="btn mt-4 w-full">Done</button>
    </Modal>
  );
}

function ManageTagRow({ g, tag }: { g: GroupData; tag: Tag }) {
  const [name, setName] = useState(tag.name);
  const [error, setError] = useState("");
  const [showColors, setShowColors] = useState(false);
  const count = g.items.filter((i) => i.tag_ids.includes(tag.id)).length;

  async function saveName() {
    const message = await g.updateTag(tag, { name });
    setError(message);
    if (message) setName(tag.name); // put the old name back
  }

  return (
    <li className="rounded-xl border p-2">
      <div className="flex items-center gap-1">
        <button type="button" onClick={() => setShowColors(!showColors)} className="icon-btn opacity-100"
          aria-label={`Change colour of #${tag.name}`}>
          <span className="h-5 w-5 rounded-full border" style={{ backgroundColor: tag.color }} />
        </button>
        <span className="text-muted">#</span>
        <input value={name} aria-label="Tag name" autoCapitalize="none"
          onChange={(e) => setName(e.target.value)}
          onBlur={saveName}
          onKeyDown={(e) => { if (e.key === "Enter") e.currentTarget.blur(); }}
          className="min-h-11 min-w-0 flex-1 rounded-lg bg-transparent px-1" />
        <span className="shrink-0 text-sm text-muted">{count}</span>
        <button type="button" onClick={() => g.deleteTag(tag)} className="icon-btn"
          aria-label={`Delete #${tag.name}`}>🗑️</button>
      </div>

      {error && <p className="px-2 text-sm">⚠️ {error}</p>}

      {showColors && (
        <div className="flex flex-wrap gap-2 p-2">
          {COLORS.map((c) => (
            <button key={c} type="button" aria-label={`Colour ${c}`}
              onClick={() => { g.updateTag(tag, { color: c }); setShowColors(false); }}
              className={`h-8 w-8 rounded-full border ${c === tag.color ? "ring-2 ring-fg ring-offset-2 ring-offset-surface" : ""}`}
              style={{ backgroundColor: c }} />
          ))}
        </div>
      )}
    </li>
  );
}
__END_OF_FILE__
echo "   ✓ components/GroupDialogs.tsx"

cat > "components/ItemRow.tsx" <<'__END_OF_FILE__'
"use client";
import TagChip from "@/components/TagChip";
import type { Item, Section } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

/**
 * One row: checkbox, title (+ note + tags), edit, delete.
 * `badge` = show which section it's in. `onGo` = title becomes a "jump to it" link (search results).
 */
export default function ItemRow({ g, item, badge, onGo }:
  { g: GroupData; item: Item; badge?: Section; onGo?: () => void }) {

  const isDupe = g.dupe && (item.id === g.dupe.original.id || item.id === g.dupe.added.id);
  const tags = g.tagsOf(item);

  const content = (
    <>
      <span className={onGo ? "underline decoration-dotted underline-offset-4" : ""}>{item.title}</span>
      {badge && (
        <span className="section-card ml-2 inline-block rounded-full border border-l-4 px-2 text-xs whitespace-nowrap"
          style={{ "--section": badge.color } as React.CSSProperties}>
          in {badge.name}
        </span>
      )}
      {item.note && <span className="block text-sm text-muted">{item.note}</span>}
      {tags.length > 0 && (
        <span className="mt-1 flex flex-wrap gap-1">
          {tags.map((t) => <TagChip key={t.id} tag={t} small />)}
        </span>
      )}
    </>
  );

  return (
    <li id={`item-${item.id}`}
      className={`flex min-h-11 items-start gap-3 rounded-lg px-2 py-2 ${isDupe ? "bg-[#f9e2a6] text-[#3d342c]" : ""}`}>
      {/* h-[1lh] = exactly one line of text tall → the checkbox centres on the FIRST line */}
      <span className="flex h-[1lh] shrink-0 items-center">
        <input type="checkbox" checked={false} onChange={() => g.onTick(item)} aria-label={`Move ${item.title}`} />
      </span>
      {onGo ? (
        <button onClick={onGo} className="min-w-0 flex-1 text-left" aria-label={`Go to ${item.title}`}>
          {content}
        </button>
      ) : (
        <span className="min-w-0 flex-1">{content}</span>
      )}
      <button onClick={() => g.setEditing(item)} className="icon-btn self-center" aria-label="Edit">✏️</button>
      <button onClick={() => g.deleteItem(item)} className="icon-btn self-center" aria-label="Delete">🗑️</button>
    </li>
  );
}
__END_OF_FILE__
echo "   ✓ components/ItemRow.tsx"

cat > "components/SearchResults.tsx" <<'__END_OF_FILE__'
"use client";
import ItemRow from "@/components/ItemRow";
import { itemMatches } from "@/lib/tags";
import type { GroupData } from "@/lib/useGroup";
import type { Item } from "@/lib/types";

/**
 * Searches every section of the group.
 * On a section page (currentSectionId set): matches from this section first,
 * then the rest under "In other sections", each with a badge.
 * Tapping a result's title calls onGoTo (jump to the item).
 */
export default function SearchResults({ g, query, currentSectionId, onGoTo }:
  { g: GroupData; query: string; currentSectionId?: string; onGoTo: (item: Item) => void }) {

  const results = g.sections.flatMap((section) =>
    g.itemsIn(section.id)
      .filter((item) => itemMatches(item, query, g.tagsById)) // #tags + title/note words
      .map((item) => ({ item, section })));

  const here = results.filter((r) => r.section.id === currentSectionId);
  const elsewhere = results.filter((r) => r.section.id !== currentSectionId);

  if (results.length === 0) return <p className="px-2 text-muted">Nothing found for “{query.trim()}”.</p>;

  return (
    <div>
      {here.length > 0 && (
        <ul className="flex flex-col">
          {here.map(({ item }) => <ItemRow key={item.id} g={g} item={item} onGo={() => onGoTo(item)} />)}
        </ul>
      )}
      {elsewhere.length > 0 && (
        <>
          {currentSectionId && (
            <p className="mt-4 mb-1 px-2 text-sm font-bold text-muted">⚠️ In other sections</p>
          )}
          <ul className="flex flex-col">
            {elsewhere.map(({ item, section }) =>
              <ItemRow key={item.id} g={g} item={item} badge={section} onGo={() => onGoTo(item)} />)}
          </ul>
        </>
      )}
    </div>
  );
}
__END_OF_FILE__
echo "   ✓ components/SearchResults.tsx"

cat > "components/SortMenu.tsx" <<'__END_OF_FILE__'
"use client";
import { useState } from "react";
import { SORT_LABELS } from "@/lib/sortItems";
import type { SortMode } from "@/lib/types";

/** Themed replacement for <select>: the native dropdown list is drawn by the OS and ignores our colours. */
export default function SortMenu({ value, onChange }: { value: SortMode; onChange: (v: SortMode) => void }) {
  const [open, setOpen] = useState(false);

  function choose(mode: SortMode) {
    onChange(mode);
    setOpen(false);
  }

  return (
    <div className="relative shrink-0" onKeyDown={(e) => { if (e.key === "Escape") setOpen(false); }}>
      <button type="button" onClick={() => setOpen(!open)} aria-haspopup="menu" aria-expanded={open}
        className="field flex w-auto items-center gap-2 bg-surface whitespace-nowrap">
        <span aria-hidden>⇅</span>
        {SORT_LABELS[value]}
      </button>

      {open && (
        <>
          {/* invisible layer behind the menu: clicking anywhere outside closes it */}
          <button type="button" aria-label="Close menu" tabIndex={-1}
            className="fixed inset-0 z-30 cursor-default" onClick={() => setOpen(false)} />

          <ul role="menu" className="absolute right-0 z-40 mt-2 w-52 rounded-xl border bg-surface p-1 text-fg shadow-xl">
            {(Object.keys(SORT_LABELS) as SortMode[]).map((mode) => {
              const selected = mode === value;
              return (
                <li key={mode}>
                  <button type="button" role="menuitemradio" aria-checked={selected} onClick={() => choose(mode)}
                    className={`flex min-h-11 w-full items-center gap-2 rounded-lg px-3 text-left ${
                      selected
                        ? "bg-accent font-bold text-on-accent"
                        : "hover:bg-[color-mix(in_srgb,var(--accent)_25%,transparent)]"
                    }`}>
                    <span className="w-4" aria-hidden>{selected ? "✓" : ""}</span>
                    {SORT_LABELS[mode]}
                  </button>
                </li>
              );
            })}
          </ul>
        </>
      )}
    </div>
  );
}
__END_OF_FILE__
echo "   ✓ components/SortMenu.tsx"

cat > "app/g/[groupId]/page.tsx" <<'__END_OF_FILE__'
"use client";
import Link from "next/link";
import { useParams, useRouter } from "next/navigation";
import { useState } from "react";
import { useGroup } from "@/lib/useGroup";
import SectionGrid from "@/components/SectionGrid";
import SearchResults from "@/components/SearchResults";
import GroupDialogs from "@/components/GroupDialogs";
import NotFound from "@/components/NotFound";
import HashtagInput from "@/components/HashtagInput";
import TagBar from "@/components/TagBar";

/** /g/<groupId> — grid of section cards + search across the whole group */
export default function GroupPage() {
  const { groupId } = useParams<{ groupId: string }>();
  const router = useRouter();
  const g = useGroup(groupId);
  const [query, setQuery] = useState("");
  const [newSection, setNewSection] = useState("");

  if (g.status === "loading") return null;
  if (g.status === "missing") return <NotFound />;

  return (
    <main className="mx-auto max-w-xl px-4 pb-28">
      <header className="sticky top-0 z-20 -mx-4 mb-4 bg-bg/90 px-4 pt-4 pb-3 backdrop-blur">
        <div className="mb-3 flex items-center gap-2">
          <Link href="/" className="icon-btn" aria-label="Back to groups">←</Link>
          <h1 className="flex-1 truncate text-2xl font-bold">{g.group?.name}</h1>
        </div>
        <HashtagInput type="search" placeholder="Search… (# for tags)" value={query}
          onChange={setQuery} tags={g.tags} autoCapitalize="none" className="field" />
        <TagBar g={g} query={query} setQuery={setQuery} />
      </header>

      {query.trim() ? (
        <SearchResults g={g} query={query}
          onGoTo={(item) => router.push(`/g/${groupId}/s/${item.section_id}?item=${item.id}`)} />
      ) : (
        <>
          <SectionGrid g={g} />

          <form onSubmit={(e) => { e.preventDefault(); g.addSection(newSection); setNewSection(""); }}
            className="mt-4 flex gap-2">
            <input placeholder="New section, e.g. Unwatched" value={newSection}
              onChange={(e) => setNewSection(e.target.value)} className="field" />
            <button className="btn btn-primary">Add</button>
          </form>

          {g.sections.length > 1 && (
            <p className="mt-3 text-center text-sm text-muted">Hold and drag a section to move it.</p>
          )}
        </>
      )}

      <GroupDialogs g={g} />
    </main>
  );
}
__END_OF_FILE__
echo "   ✓ app/g/[groupId]/page.tsx"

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
  const [draft, setDraft] = useState("");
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
            <form className="mb-3 flex gap-2"
              onSubmit={async (e) => {
                e.preventDefault();
                if (await g.addItem(section.id, draft)) setDraft(""); // keep the text if it wasn't added
              }}>
              <HashtagInput placeholder="Add… e.g. Drive 2011 #thriller" value={draft}
                onChange={setDraft} tags={g.tags} className="field" />
              <button className="btn btn-primary" aria-label="Add item">+</button>
            </form>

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
echo "✅ Done. Now run tags.sql in Supabase (SQL Editor), then:"
echo "   npm run dev → test it → git add -A && git commit && git push"
