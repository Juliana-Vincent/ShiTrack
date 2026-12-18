#!/bin/bash
# Movie Tracker update 2:
#  - fix: dragging a section card no longer opens it
#  - search results: tap an item to jump to it (opens its section, scrolls, highlights)
# Run from the project root:  bash apply-update-2.sh
set -e

if [ ! -f package.json ] || [ ! -d app ]; then
  echo "❌ Run this from the project root (the folder with package.json and app/)."
  exit 1
fi
if [ ! -f lib/useGroup.ts ]; then
  echo "❌ Run apply-update.sh first (lib/useGroup.ts is missing)."
  exit 1
fi
if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
  echo "⚠️  You have uncommitted changes. Commit first so you can undo this update with git."
  read -r -p "Continue anyway? [y/N] " answer
  [ "$answer" = "y" ] || [ "$answer" = "Y" ] || exit 1
fi

echo "📝 Writing files..."
mkdir -p lib components "app/g/[groupId]/s/[sectionId]"

cat > "components/SectionGrid.tsx" <<'__END_OF_FILE__'
"use client";
import { useRouter } from "next/navigation";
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
  const sensors = useSensors(
    useSensor(MouseSensor, { activationConstraint: { distance: 8 } }),               // Mac: drag after moving 8 px
    useSensor(TouchSensor, { activationConstraint: { delay: 250, tolerance: 5 } }),  // iPhone: long-press, then drag
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  );

  function onDragEnd(e: DragEndEvent) {
    if (e.over) g.reorderSections(String(e.active.id), String(e.over.id));
  }

  return (
    <DndContext sensors={sensors} collisionDetection={closestCenter} onDragEnd={onDragEnd}>
      <SortableContext items={g.sections.map((s) => s.id)} strategy={rectSortingStrategy}>
        <ul className="grid grid-cols-2 gap-3 sm:grid-cols-3">
          {g.sections.map((s) => (
            <SectionCard key={s.id} section={s} count={g.items.filter((i) => i.section_id === s.id).length} />
          ))}
        </ul>
      </SortableContext>
    </DndContext>
  );
}

function SectionCard({ section, count }: { section: Section; count: number }) {
  const router = useRouter();
  const { attributes, listeners, setNodeRef, transform, transition, isDragging } =
    useSortable({ id: section.id });

  // Not a <Link>: after a drag, dnd-kit stops the click from reaching React,
  // but the browser would still follow an <a href>. A plain element + router.push
  // means "no click handler ran" = "nothing opens".
  const open = () => router.push(`/g/${section.group_id}/s/${section.id}`);

  return (
    <li ref={setNodeRef} {...attributes} {...listeners}
      role="link"
      onClick={open}
      onKeyDown={(e) => {
        if (e.key === "Enter") open();
        else listeners?.onKeyDown?.(e); // Space / arrows still drag with the keyboard
      }}
      style={{
        "--section": section.color,
        transform: CSS.Transform.toString(transform),
        transition,
      } as React.CSSProperties}
      className={`section-card flex min-h-24 cursor-pointer touch-manipulation flex-col justify-between gap-2 rounded-2xl border border-l-4 p-4 select-none [-webkit-touch-callout:none] ${
        isDragging ? "relative z-10 scale-105 shadow-xl" : ""}`}>
      <span className="font-bold break-words">{section.name}</span>
      <span className="text-sm text-muted">{count} {count === 1 ? "item" : "items"}</span>
    </li>
  );
}
__END_OF_FILE__
echo "   ✓ components/SectionGrid.tsx"

cat > "components/ItemRow.tsx" <<'__END_OF_FILE__'
"use client";
import type { Item, Section } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

/**
 * One row: checkbox, title, rename, delete.
 * `badge` = show which section it's in. `onGo` = title becomes a "jump to it" link (search results).
 */
export default function ItemRow({ g, item, badge, onGo }:
  { g: GroupData; item: Item; badge?: Section; onGo?: () => void }) {

  const isDupe = g.dupe && (item.id === g.dupe.original.id || item.id === g.dupe.added.id);

  const label = (
    <>
      {item.title}
      {badge && (
        <span className="section-card ml-2 inline-block rounded-full border border-l-4 px-2 text-xs whitespace-nowrap no-underline"
          style={{ "--section": badge.color } as React.CSSProperties}>
          in {badge.name}
        </span>
      )}
    </>
  );

  return (
    <li id={`item-${item.id}`}
      className={`flex min-h-11 items-center gap-3 rounded-lg px-2 ${isDupe ? "bg-[#f9e2a6] text-[#3d342c]" : ""}`}>
      <input type="checkbox" checked={false} onChange={() => g.onTick(item)} aria-label={`Move ${item.title}`} />
      {onGo ? (
        <button onClick={onGo} className="flex-1 text-left underline decoration-dotted underline-offset-4"
          aria-label={`Go to ${item.title}`}>
          {label}
        </button>
      ) : (
        <span className="flex-1">{label}</span>
      )}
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
      .filter((item) => normalize(item.title).includes(q))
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

cat > "lib/flash.ts" <<'__END_OF_FILE__'
/** Scrolls to an item row and makes it blink once (see .flash in globals.css). */
export function flashItem(id: string) {
  const el = document.getElementById(`item-${id}`);
  if (!el) return;
  el.scrollIntoView({ behavior: "smooth", block: "center" });
  el.classList.remove("flash");
  void el.offsetWidth; // restart the animation if it's already running
  el.classList.add("flash");
}
__END_OF_FILE__
echo "   ✓ lib/flash.ts"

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
        <input type="search" placeholder="Search in all sections…" value={query}
          onChange={(e) => setQuery(e.target.value)} className="field" />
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
import { SORT_LABELS } from "@/lib/sortItems";
import { COLORS } from "@/helpers/colors";
import ItemRow from "@/components/ItemRow";
import SearchResults from "@/components/SearchResults";
import GroupDialogs from "@/components/GroupDialogs";
import NotFound from "@/components/NotFound";
import { flashItem } from "@/lib/flash";
import type { Item, SortMode } from "@/lib/types";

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
          <SearchResults g={g} query={query} currentSectionId={section.id} onGoTo={goTo} />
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

if grep -q "\.flash" app/globals.css; then
  echo "   ✓ app/globals.css already has .flash"
else
  cat >> app/globals.css <<'__END_OF_FILE__'

/* jump-to-item highlight */
@keyframes flash {
  0%, 40% { background-color: var(--accent); }
  100% { background-color: transparent; }
}
.flash { animation: flash 2s ease-out; }
__END_OF_FILE__
  echo "   ✓ app/globals.css (added .flash)"
fi

echo "🔍 Checking that everything compiles..."
npx tsc --noEmit && echo "   ✓ no TypeScript errors"
echo ""
echo "✅ Done. npm run dev → test it, then git add -A && git commit && git push"
