#!/bin/bash
# Movie Tracker update 3: notes on items (max 50 characters)
#  - ✏️ opens an Edit dialog with Title + Note (live duplicate warning, 0/50 counter)
#  - the note shows under the title; search also looks in notes
# Run from the project root:  bash apply-update-3.sh
set -e

if [ ! -f package.json ] || [ ! -d app ]; then
  echo "❌ Run this from the project root (the folder with package.json and app/)."
  exit 1
fi
if [ ! -f lib/flash.ts ]; then
  echo "❌ Run apply-update.sh and apply-update-2.sh first."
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
};

/** Max note length (the database checks the same limit). */
export const NOTE_MAX = 50;
__END_OF_FILE__
echo "   ✓ lib/types.ts"

cat > "lib/useGroup.ts" <<'__END_OF_FILE__'
"use client";
import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/lib/supabase";
import { useDialogs } from "@/components/Dialogs";
import { DATA_CHANGED, useUndo } from "@/components/Undo";
import { isDuplicate } from "@/lib/duplicates";
import { sortItems } from "@/lib/sortItems";
import { COLORS } from "@/helpers/colors";
import { NOTE_MAX, type Group, type Item, type Section } from "@/lib/types";

type LoadResult =
  | { kind: "ready"; group: Group; sections: Section[]; items: Item[] }
  | { kind: "missing" }
  | { kind: "error"; message: string };

/** Reads a group with its sections and items from the database. */
async function fetchGroup(groupId: string): Promise<LoadResult> {
  const { data: group, error } = await supabase.from("groups").select("*").eq("id", groupId).maybeSingle();
  if (error || !group) return { kind: "missing" }; // wrong id in the URL, or the group was deleted

  const { data: sections, error: e1 } = await supabase
    .from("sections").select("*").eq("group_id", groupId).order("position");
  if (e1) return { kind: "error", message: e1.message };

  let items: Item[] = [];
  if (sections.length > 0) {
    const { data, error: e2 } = await supabase
      .from("items").select("*").in("section_id", sections.map((s) => s.id));
    if (e2) return { kind: "error", message: e2.message };
    items = data;
  }
  return { kind: "ready", group, sections, items };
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
  const [status, setStatus] = useState<"loading" | "ready" | "missing">("loading");
  const [moving, setMoving] = useState<Item | null>(null);
  const [dupe, setDupe] = useState<{ original: Item; added: Item } | null>(null);
  const [editing, setEditing] = useState<Item | null>(null); // item open in the Edit dialog

  // fetching and putting into state are separate: React's rules want setState
  // only in callbacks (.then), not directly in an effect
  const load = useCallback(() =>
    fetchGroup(groupId).then((r) => {
      if (r.kind === "error") return alert(r.message);
      if (r.kind === "missing") return setStatus("missing");
      setGroup(r.group);
      setSections(r.sections);
      setItems(r.items);
      setStatus("ready");
    }), [groupId]);

  useEffect(() => {
    load();
    // reload when an undo happened somewhere
    window.addEventListener(DATA_CHANGED, load);
    return () => window.removeEventListener(DATA_CHANGED, load);
  }, [load]);

  // ---------- reading ----------

  /** A section's items in the order you see them (its own sort mode). */
  function itemsIn(sectionId: string) {
    const section = sections.find((s) => s.id === sectionId);
    return sortItems(items.filter((i) => i.section_id === sectionId), section?.sort ?? "custom");
  }

  function sectionOf(item: Item) {
    return sections.find((s) => s.id === item.section_id);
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
        const { error: e2 } = await supabase.from("items").insert(sectionItems);
        if (e2) alert(e2.message);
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

  // ---------- items ----------

  async function addItem(sectionId: string, rawTitle: string) {
    const title = rawTitle.trim();
    if (!title) return;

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
    if (error) return alert(error.message);

    if (original) setDupe({ original, added: data });
    load();
  }

  /** Saves the Edit dialog (title + note). The dialog itself warns about duplicate titles. */
  async function saveItem(item: Item, rawTitle: string, rawNote: string) {
    const title = rawTitle.trim();
    const note = rawNote.trim().slice(0, NOTE_MAX) || null; // empty note → null
    if (!title) return;
    setEditing(null);
    if (title === item.title && note === item.note) return; // nothing changed

    const { error } = await supabase.from("items").update({ title, note }).eq("id", item.id);
    if (error) return alert(error.message);
    offerUndo(`Edited “${title}”`, async () => {
      const { error } = await supabase
        .from("items").update({ title: item.title, note: item.note }).eq("id", item.id);
      if (error) alert(error.message);
    });
    load();
  }

  async function deleteItem(item: Item) {
    const { error } = await supabase.from("items").delete().eq("id", item.id);
    if (error) return alert(error.message);
    setDupe(null);
    offerUndo(`Deleted “${item.title}”`, async () => {
      const { error } = await supabase.from("items").insert(item);
      if (error) alert(error.message);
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
    status, group, sections, items, moving, dupe, editing,
    itemsIn, sectionOf,
    addSection, updateSection, renameSection, removeSection, reorderSections,
    addItem, saveItem, deleteItem, moveItem, onTick,
    setMoving, setDupe, setEditing,
  };
}

export type GroupData = ReturnType<typeof useGroup>;
__END_OF_FILE__
echo "   ✓ lib/useGroup.ts"

cat > "components/ItemRow.tsx" <<'__END_OF_FILE__'
"use client";
import type { Item, Section } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

/**
 * One row: checkbox, title (+ note), edit, delete.
 * `badge` = show which section it's in. `onGo` = title becomes a "jump to it" link (search results).
 */
export default function ItemRow({ g, item, badge, onGo }:
  { g: GroupData; item: Item; badge?: Section; onGo?: () => void }) {

  const isDupe = g.dupe && (item.id === g.dupe.original.id || item.id === g.dupe.added.id);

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
    </>
  );

  return (
    <li id={`item-${item.id}`}
      className={`flex min-h-11 items-center gap-3 rounded-lg px-2 py-1 ${isDupe ? "bg-[#f9e2a6] text-[#3d342c]" : ""}`}>
      <input type="checkbox" checked={false} onChange={() => g.onTick(item)} aria-label={`Move ${item.title}`} />
      {onGo ? (
        <button onClick={onGo} className="min-w-0 flex-1 text-left" aria-label={`Go to ${item.title}`}>
          {content}
        </button>
      ) : (
        <span className="min-w-0 flex-1">{content}</span>
      )}
      <button onClick={() => g.setEditing(item)} className="icon-btn" aria-label="Edit">✏️</button>
      <button onClick={() => g.deleteItem(item)} className="icon-btn" aria-label="Delete">🗑️</button>
    </li>
  );
}
__END_OF_FILE__
echo "   ✓ components/ItemRow.tsx"

cat > "components/GroupDialogs.tsx" <<'__END_OF_FILE__'
"use client";
import { useState } from "react";
import Modal from "@/components/Modal";
import { isDuplicate } from "@/lib/duplicates";
import { NOTE_MAX, type Item } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

/** The "move to…", "duplicate found" and "edit" dialogs, shared by both pages. */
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
    </>
  );
}

function EditItemDialog({ g, item }: { g: GroupData; item: Item }) {
  const [title, setTitle] = useState(item.title);
  const [note, setNote] = useState(item.note ?? "");

  // live warning instead of a second popup on Save
  const clash = title.trim() !== "" && title.trim() !== item.title
    ? g.items.find((i) => i.id !== item.id && isDuplicate(i.title, title))
    : undefined;

  return (
    <Modal onClose={() => g.setEditing(null)}>
      <form onSubmit={(e) => { e.preventDefault(); g.saveItem(item, title, note); }}>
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

        <div className="mt-5 flex justify-end gap-2">
          <button type="button" onClick={() => g.setEditing(null)} className="btn">Cancel</button>
          <button className="btn btn-primary">Save</button>
        </div>
      </form>
    </Modal>
  );
}
__END_OF_FILE__
echo "   ✓ components/GroupDialogs.tsx"

cat > "components/SearchResults.tsx" <<'__END_OF_FILE__'
"use client";
import ItemRow from "@/components/ItemRow";
import { normalize } from "@/lib/duplicates";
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

  const q = normalize(query);
  const results = g.sections.flatMap((section) =>
    g.itemsIn(section.id)
      .filter((item) => normalize(`${item.title} ${item.note ?? ""}`).includes(q)) // title or note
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

echo "🔍 Checking that everything compiles..."
npx tsc --noEmit && echo "   ✓ no TypeScript errors"
echo ""
echo "✅ Done. One more thing: run this SQL in Supabase (SQL Editor):"
echo ""
echo "      alter table items"
echo "        add constraint note_max_50 check (char_length(note) <= 50);"
echo ""
echo "   Then npm run dev → test it → git add -A && git commit && git push"
