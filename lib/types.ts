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
