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
