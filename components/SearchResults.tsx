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
