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
