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
