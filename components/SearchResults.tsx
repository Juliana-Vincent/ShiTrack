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
