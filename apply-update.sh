#!/bin/bash
# Movie Tracker update: section grid, section pages, per-section sort,
# drag & drop, duplicates always after the original.
# Run it from the project root:  bash apply-update.sh
set -e

if [ ! -f package.json ] || [ ! -d app ]; then
  echo "❌ Run this from the project root (the folder with package.json and app/)."
  exit 1
fi

if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
  echo "⚠️  You have uncommitted changes. Commit first so you can undo this update with git."
  read -r -p "Continue anyway? [y/N] " answer
  [ "$answer" = "y" ] || [ "$answer" = "Y" ] || exit 1
fi

echo "📦 Installing drag & drop..."
npm install @dnd-kit/core @dnd-kit/sortable @dnd-kit/utilities

echo "📝 Writing files..."
mkdir -p lib components "app/g/[groupId]/s/[sectionId]"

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
};
__END_OF_FILE__
echo "   ✓ lib/types.ts"

cat > "lib/sortItems.ts" <<'__END_OF_FILE__'
import type { Item, SortMode } from "@/lib/types";

export const SORT_LABELS: Record<SortMode, string> = {
  custom: "Custom order",
  az: "A–Z",
  oldest: "Oldest first",
  newest: "Newest first",
};

const compare: Record<SortMode, (a: Item, b: Item) => number> = {
  custom: (a, b) => a.position - b.position,
  az: (a, b) => a.title.localeCompare(b.title, undefined, { sensitivity: "base", numeric: true }),
  // created_at is an ISO string, so comparing it as text = comparing dates
  oldest: (a, b) => a.created_at.localeCompare(b.created_at),
  newest: (a, b) => b.created_at.localeCompare(a.created_at),
};

/**
 * Sorts one section's items.
 * A duplicate is always placed right after its original, whatever the sort mode.
 */
export function sortItems(items: Item[], mode: SortMode): Item[] {
  const ids = new Set(items.map((i) => i.id));
  // only "attached" if the original is in the same list
  const isAttached = (i: Item) => i.duplicate_of !== null && ids.has(i.duplicate_of);

  // original id -> its duplicates
  const dupsOf = new Map<string, Item[]>();
  for (const i of items) {
    if (!isAttached(i)) continue;
    dupsOf.set(i.duplicate_of!, [...(dupsOf.get(i.duplicate_of!) ?? []), i]);
  }

  const result: Item[] = [];
  const add = (i: Item) => {
    result.push(i);
    (dupsOf.get(i.id) ?? []).sort(compare.oldest).forEach(add); // then its duplicates
  };

  items.filter((i) => !isAttached(i)).sort(compare[mode]).forEach(add);
  return result;
}
__END_OF_FILE__
echo "   ✓ lib/sortItems.ts"

cat > "lib/useGroup.ts" <<'__END_OF_FILE__'
"use client";
import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/lib/supabase";
import { useDialogs } from "@/components/Dialogs";
import { DATA_CHANGED, useUndo } from "@/components/Undo";
import { isDuplicate } from "@/lib/duplicates";
import { sortItems } from "@/lib/sortItems";
import { COLORS } from "@/helpers/colors";
import type { Group, Item, Section } from "@/lib/types";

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

  async function renameItem(item: Item) {
    const title = (await ask.prompt("Rename", item.title))?.trim();
    if (!title || title === item.title) return;
    const clash = items.find((i) => i.id !== item.id && isDuplicate(i.title, title));
    if (clash && !(await ask.confirm(`There's already “${clash.title}”. Rename anyway?`))) return;

    const { error } = await supabase.from("items").update({ title }).eq("id", item.id);
    if (error) return alert(error.message);
    offerUndo(`Renamed to “${title}”`, async () => {
      const { error } = await supabase.from("items").update({ title: item.title }).eq("id", item.id);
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
    status, group, sections, items, moving, dupe,
    itemsIn, sectionOf,
    addSection, updateSection, renameSection, removeSection, reorderSections,
    addItem, renameItem, deleteItem, moveItem, onTick,
    setMoving, setDupe,
  };
}

export type GroupData = ReturnType<typeof useGroup>;
__END_OF_FILE__
echo "   ✓ lib/useGroup.ts"

cat > "components/AuthGate.tsx" <<'__END_OF_FILE__'
"use client";
import { useEffect, useState } from "react";
import type { Session } from "@supabase/supabase-js";
import { supabase } from "@/lib/supabase";
import Login from "@/components/Login";

/** Shows the login screen on every page until you're logged in. */
export default function AuthGate({ children }: { children: React.ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    supabase.auth.getSession().then(({ data }) => {
      setSession(data.session);
      setLoading(false);
    });
    const { data: sub } = supabase.auth.onAuthStateChange((_event, s) => setSession(s));
    return () => sub.subscription.unsubscribe();
  }, []);

  if (loading) return null;
  return session ? <>{children}</> : <Login />;
}
__END_OF_FILE__
echo "   ✓ components/AuthGate.tsx"

cat > "components/Undo.tsx" <<'__END_OF_FILE__'
"use client";
import { createContext, useCallback, useContext, useEffect, useState } from "react";

type Undo = { label: string; run: () => Promise<void> };
type Offer = (label: string, run: () => Promise<void>) => void;

/** Event that tells open pages to reload their data (fired after an undo). */
export const DATA_CHANGED = "data-changed";

const UndoContext = createContext<Offer | null>(null);

export function useUndo() {
  const offer = useContext(UndoContext);
  if (!offer) throw new Error("useUndo must be used inside <UndoProvider>");
  return offer;
}

// Lives in the layout, so the undo bar survives going to another page
// (e.g. after deleting a section you land on the grid and can still undo).
export function UndoProvider({ children }: { children: React.ReactNode }) {
  const [undo, setUndo] = useState<Undo | null>(null);
  const offer = useCallback<Offer>((label, run) => setUndo({ label, run }), []);

  useEffect(() => {
    if (!undo) return;
    const t = setTimeout(() => setUndo(null), 6000);
    return () => clearTimeout(t);
  }, [undo]);

  async function runUndo() {
    if (!undo) return;
    const u = undo;
    setUndo(null);
    await u.run();
    window.dispatchEvent(new Event(DATA_CHANGED));
  }

  return (
    <UndoContext.Provider value={offer}>
      {children}
      {undo && (
        <div className="fixed bottom-[calc(1rem+env(safe-area-inset-bottom))] left-1/2 z-40 flex -translate-x-1/2 items-center gap-4 rounded-xl bg-fg px-4 py-2 text-bg shadow-lg">
          <span>{undo.label}</span>
          <button onClick={runUndo} className="font-bold underline">Undo</button>
        </div>
      )}
    </UndoContext.Provider>
  );
}
__END_OF_FILE__
echo "   ✓ components/Undo.tsx"

cat > "components/NotFound.tsx" <<'__END_OF_FILE__'
import Link from "next/link";

export default function NotFound() {
  return (
    <main className="mx-auto max-w-xl p-6">
      <p className="mb-4">This doesn’t exist (anymore).</p>
      <Link href="/" className="btn btn-primary inline-flex items-center">Back to groups</Link>
    </main>
  );
}
__END_OF_FILE__
echo "   ✓ components/NotFound.tsx"

cat > "components/ItemRow.tsx" <<'__END_OF_FILE__'
"use client";
import type { Item, Section } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

/** One row: checkbox, title, rename, delete. `badge` = show which section it's in. */
export default function ItemRow({ g, item, badge }: { g: GroupData; item: Item; badge?: Section }) {
  const isDupe = g.dupe && (item.id === g.dupe.original.id || item.id === g.dupe.added.id);

  return (
    <li className={`flex min-h-11 items-center gap-3 rounded-lg px-2 ${isDupe ? "bg-[#f9e2a6] text-[#3d342c]" : ""}`}>
      <input type="checkbox" checked={false} onChange={() => g.onTick(item)} aria-label={`Move ${item.title}`} />
      <span className="flex-1">
        {item.title}
        {badge && (
          <span className="section-card ml-2 inline-block rounded-full border border-l-4 px-2 text-xs whitespace-nowrap"
            style={{ "--section": badge.color } as React.CSSProperties}>
            in {badge.name}
          </span>
        )}
      </span>
      <button onClick={() => g.renameItem(item)} className="icon-btn" aria-label="Rename">✏️</button>
      <button onClick={() => g.deleteItem(item)} className="icon-btn" aria-label="Delete">🗑️</button>
    </li>
  );
}
__END_OF_FILE__
echo "   ✓ components/ItemRow.tsx"

cat > "components/SearchResults.tsx" <<'__END_OF_FILE__'
"use client";
import ItemRow from "@/components/ItemRow";
import { normalize } from "@/lib/duplicates";
import type { GroupData } from "@/lib/useGroup";

/**
 * Searches every section of the group.
 * On a section page (currentSectionId set): matches from this section first,
 * then the rest under "In other sections", each with a badge.
 */
export default function SearchResults({ g, query, currentSectionId }:
  { g: GroupData; query: string; currentSectionId?: string }) {

  const q = normalize(query);
  const results = g.sections.flatMap((section) =>
    g.itemsIn(section.id)
      .filter((item) => normalize(item.title).includes(q))
      .map((item) => ({ item, section })));

  const here = results.filter((r) => r.section.id === currentSectionId);
  const elsewhere = results.filter((r) => r.section.id !== currentSectionId);

  if (results.length === 0) return <p className="px-2 text-muted">Nothing found for “{query.trim()}”.</p>;

  return (
    <div>
      {here.length > 0 && (
        <ul className="flex flex-col">
          {here.map(({ item }) => <ItemRow key={item.id} g={g} item={item} />)}
        </ul>
      )}
      {elsewhere.length > 0 && (
        <>
          {currentSectionId && (
            <p className="mt-4 mb-1 px-2 text-sm font-bold text-muted">⚠️ In other sections</p>
          )}
          <ul className="flex flex-col">
            {elsewhere.map(({ item, section }) =>
              <ItemRow key={item.id} g={g} item={item} badge={section} />)}
          </ul>
        </>
      )}
    </div>
  );
}
__END_OF_FILE__
echo "   ✓ components/SearchResults.tsx"

cat > "components/GroupDialogs.tsx" <<'__END_OF_FILE__'
"use client";
import Modal from "@/components/Modal";
import type { GroupData } from "@/lib/useGroup";

/** The "move to…" and "duplicate found" dialogs, shared by both pages. */
export default function GroupDialogs({ g }: { g: GroupData }) {
  const { moving, dupe } = g;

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
    </>
  );
}
__END_OF_FILE__
echo "   ✓ components/GroupDialogs.tsx"

cat > "components/SectionGrid.tsx" <<'__END_OF_FILE__'
"use client";
import Link from "next/link";
import { useRef } from "react";
import {
  DndContext, closestCenter, KeyboardSensor, MouseSensor, TouchSensor,
  useSensor, useSensors, type DragEndEvent,
} from "@dnd-kit/core";
import {
  SortableContext, rectSortingStrategy, sortableKeyboardCoordinates, useSortable,
} from "@dnd-kit/sortable";
import { CSS } from "@dnd-kit/utilities";
import type { Section } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

export default function SectionGrid({ g }: { g: GroupData }) {
  // a drop also fires a click → remember we just dragged, so the card doesn't open
  const justDragged = useRef(false);

  const sensors = useSensors(
    useSensor(MouseSensor, { activationConstraint: { distance: 8 } }),               // Mac: drag after moving 8 px
    useSensor(TouchSensor, { activationConstraint: { delay: 250, tolerance: 5 } }),  // iPhone: long-press, then drag
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  );

  function onDragEnd(e: DragEndEvent) {
    if (e.over) g.reorderSections(String(e.active.id), String(e.over.id));
    setTimeout(() => { justDragged.current = false; }, 0);
  }

  return (
    <DndContext sensors={sensors} collisionDetection={closestCenter}
      onDragStart={() => { justDragged.current = true; }}
      onDragEnd={onDragEnd}
      onDragCancel={() => { justDragged.current = false; }}>
      <SortableContext items={g.sections.map((s) => s.id)} strategy={rectSortingStrategy}>
        <ul className="grid grid-cols-2 gap-3 sm:grid-cols-3">
          {g.sections.map((s) => (
            <SectionCard key={s.id} section={s} count={g.items.filter((i) => i.section_id === s.id).length}
              onOpenClick={(e) => { if (justDragged.current) e.preventDefault(); }} />
          ))}
        </ul>
      </SortableContext>
    </DndContext>
  );
}

function SectionCard({ section, count, onOpenClick }:
  { section: Section; count: number; onOpenClick: (e: React.MouseEvent) => void }) {

  const { attributes, listeners, setNodeRef, transform, transition, isDragging } =
    useSortable({ id: section.id });

  return (
    <li ref={setNodeRef} {...attributes} {...listeners}
      style={{
        "--section": section.color,
        transform: CSS.Transform.toString(transform),
        transition,
      } as React.CSSProperties}
      className={`section-card touch-manipulation rounded-2xl border border-l-4 select-none ${
        isDragging ? "relative z-10 scale-105 shadow-xl" : ""}`}>
      <Link href={`/g/${section.group_id}/s/${section.id}`} draggable={false} onClick={onOpenClick}
        className="flex min-h-24 flex-col justify-between gap-2 p-4 [-webkit-touch-callout:none]">
        <span className="font-bold break-words">{section.name}</span>
        <span className="text-sm text-muted">{count} {count === 1 ? "item" : "items"}</span>
      </Link>
    </li>
  );
}
__END_OF_FILE__
echo "   ✓ components/SectionGrid.tsx"

cat > "components/Groups.tsx" <<'__END_OF_FILE__'
"use client";
import Link from "next/link";
import { useEffect, useState } from "react";
import { supabase } from "@/lib/supabase";
import { useDialogs } from "@/components/Dialogs";
import type { Group } from "@/lib/types";

export default function Groups() {
  const ask = useDialogs();
  const [groups, setGroups] = useState<Group[]>([]);
  const [name, setName] = useState("");

  function load() {
    supabase.from("groups").select("id, name, position").order("position")
      .then(({ data, error }) => {
        if (error) alert(error.message);
        else setGroups(data);
      });
  }

  useEffect(() => { load(); }, []);

  async function addGroup(e: React.FormEvent) {
    e.preventDefault();
    const trimmed = name.trim();
    if (!trimmed) return;
    const lastPos = groups.at(-1)?.position ?? 0;
    const { error } = await supabase.from("groups").insert({ name: trimmed, position: lastPos + 1 });
    if (error) return alert(error.message);
    setName("");
    load();
  }

  async function renameGroup(g: Group) {
    const newName = (await ask.prompt("Rename group", g.name))?.trim();
    if (!newName || newName === g.name) return;
    const { error } = await supabase.from("groups").update({ name: newName }).eq("id", g.id);
    if (error) return alert(error.message);
    load();
  }

  async function removeGroup(g: Group) {
    if (!(await ask.confirm(`Delete “${g.name}” with ALL its sections and items?`, { danger: true }))) return;
    const { error } = await supabase.from("groups").delete().eq("id", g.id);
    if (error) return alert(error.message);
    load();
  }

  return (
    <main className="mx-auto max-w-xl px-4 pt-6 pb-28">
      <div className="mb-6 flex items-center justify-between">
        <h1 className="text-3xl font-bold">Groups</h1>
        <button onClick={() => supabase.auth.signOut()} className="btn">Log out</button>
      </div>

      <ul className="mb-4 flex flex-col gap-3">
        {groups.map((g) => (
          <li key={g.id} className="flex items-center gap-1 rounded-2xl border bg-surface p-2">
            <Link href={`/g/${g.id}`} className="flex min-h-11 flex-1 items-center px-3 text-lg font-bold">
              {g.name}
            </Link>
            <button onClick={() => renameGroup(g)} className="icon-btn" aria-label="Rename group">✏️</button>
            <button onClick={() => removeGroup(g)} className="icon-btn" aria-label="Delete group">🗑️</button>
          </li>
        ))}
      </ul>

      <form onSubmit={addGroup} className="flex gap-2">
        <input placeholder="New group, e.g. Movies" value={name}
          onChange={(e) => setName(e.target.value)} className="field" />
        <button className="btn btn-primary">Add</button>
      </form>
    </main>
  );
}
__END_OF_FILE__
echo "   ✓ components/Groups.tsx"

cat > "app/page.tsx" <<'__END_OF_FILE__'
import Groups from "@/components/Groups";

export default function Home() {
  return <Groups />;
}
__END_OF_FILE__
echo "   ✓ app/page.tsx"

cat > "app/g/[groupId]/page.tsx" <<'__END_OF_FILE__'
"use client";
import Link from "next/link";
import { useParams } from "next/navigation";
import { useState } from "react";
import { useGroup } from "@/lib/useGroup";
import SectionGrid from "@/components/SectionGrid";
import SearchResults from "@/components/SearchResults";
import GroupDialogs from "@/components/GroupDialogs";
import NotFound from "@/components/NotFound";

/** /g/<groupId> — grid of section cards + search across the whole group */
export default function GroupPage() {
  const { groupId } = useParams<{ groupId: string }>();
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
        <input type="search" placeholder="Search in all sections…" value={query}
          onChange={(e) => setQuery(e.target.value)} className="field" />
      </header>

      {query.trim() ? (
        <SearchResults g={g} query={query} />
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
import { useState } from "react";
import { useGroup } from "@/lib/useGroup";
import { SORT_LABELS } from "@/lib/sortItems";
import { COLORS } from "@/helpers/colors";
import ItemRow from "@/components/ItemRow";
import SearchResults from "@/components/SearchResults";
import GroupDialogs from "@/components/GroupDialogs";
import NotFound from "@/components/NotFound";
import type { SortMode } from "@/lib/types";

/** /g/<groupId>/s/<sectionId> — one section's items */
export default function SectionPage() {
  const { groupId, sectionId } = useParams<{ groupId: string; sectionId: string }>();
  const router = useRouter();
  const g = useGroup(groupId);
  const [query, setQuery] = useState("");
  const [draft, setDraft] = useState("");
  const [showColors, setShowColors] = useState(false);

  if (g.status === "loading") return null;
  const section = g.sections.find((s) => s.id === sectionId);
  if (g.status === "missing" || !section) return <NotFound />;

  const list = g.itemsIn(section.id);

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
            <input type="search" placeholder="Search in all sections…" value={query}
              onChange={(e) => setQuery(e.target.value)} className="field" />
            <select value={section.sort} aria-label="Sort"
              onChange={(e) => g.updateSection(section, { sort: e.target.value as SortMode })}
              className="field w-auto">
              {Object.entries(SORT_LABELS).map(([value, label]) => (
                <option key={value} value={value}>{label}</option>
              ))}
            </select>
          </div>
        </header>

        {query.trim() ? (
          <SearchResults g={g} query={query} currentSectionId={section.id} />
        ) : (
          <>
            <form onSubmit={(e) => { e.preventDefault(); g.addItem(section.id, draft); setDraft(""); }}
              className="mb-3 flex gap-2">
              <input placeholder="Add…" value={draft} onChange={(e) => setDraft(e.target.value)} className="field" />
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

if [ -f components/GroupView.tsx ]; then
  rm components/GroupView.tsx
  echo "   ✓ removed components/GroupView.tsx (its logic is now in lib/useGroup.ts)"
fi

echo "🧩 Updating app/layout.tsx..."
node - <<'__END_OF_FILE__'
const fs = require("fs");
const p = "app/layout.tsx";
let s = fs.readFileSync(p, "utf8");

if (s.includes("<AuthGate>")) {
  console.log("   ✓ already updated");
  process.exit(0);
}

// 1) imports: add after the last import line
const add = [];
if (!s.includes("@/components/Undo")) add.push('import { UndoProvider } from "@/components/Undo";');
if (!s.includes("@/components/AuthGate")) add.push('import AuthGate from "@/components/AuthGate";');
const lines = s.split("\n");
let last = -1;
lines.forEach((l, i) => { if (l.startsWith("import ")) last = i; });
lines.splice(last + 1, 0, ...add);
s = lines.join("\n");

// 2) wrap {children}
if (!s.includes("{children}")) {
  console.log("   ❌ couldn't find {children} in app/layout.tsx — edit it by hand (see chat).");
  process.exit(1);
}
s = s.replace("{children}", "<UndoProvider>\n            <AuthGate>{children}</AuthGate>\n          </UndoProvider>");
fs.writeFileSync(p, s);
console.log("   ✓ app/layout.tsx");
__END_OF_FILE__

echo "🔍 Checking that everything compiles..."
npx tsc --noEmit && echo "   ✓ no TypeScript errors"

echo ""
echo "✅ Done. Two things left:"
echo "   1. Run this SQL in Supabase (SQL Editor) if you haven't yet:"
echo ""
echo "      alter table sections"
echo "        add column sort text not null default 'custom'"
echo "        check (sort in ('custom', 'az', 'oldest', 'newest'));"
echo ""
echo "      alter table items"
echo "        add column duplicate_of uuid references items on delete set null;"
echo ""
echo "   2. npm run dev  → test it, then git add -A && git commit && git push"
