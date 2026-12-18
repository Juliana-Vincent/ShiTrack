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
