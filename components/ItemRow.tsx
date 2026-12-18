"use client";
import TagChip from "@/components/TagChip";
import type { Item, Section } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

/**
 * One row: checkbox, title (+ note + tags), edit, delete.
 * `badge` = show which section it's in. `onGo` = title becomes a "jump to it" link (search results).
 */
export default function ItemRow({ g, item, badge, onGo }:
  { g: GroupData; item: Item; badge?: Section; onGo?: () => void }) {

  const isDupe = g.dupe && (item.id === g.dupe.original.id || item.id === g.dupe.added.id);
  const tags = g.tagsOf(item);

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
      {tags.length > 0 && (
        <span className="mt-1 flex flex-wrap gap-1">
          {tags.map((t) => <TagChip key={t.id} tag={t} small />)}
        </span>
      )}
    </>
  );

  return (
    <li id={`item-${item.id}`}
      className={`flex min-h-11 items-start gap-3 rounded-lg px-2 py-2 ${isDupe ? "bg-[#f9e2a6] text-[#3d342c]" : ""}`}>
      {/* h-[1lh] = exactly one line of text tall → the checkbox centres on the FIRST line */}
      <span className="flex h-[1lh] shrink-0 items-center">
        <input type="checkbox" checked={false} onChange={() => g.onTick(item)} aria-label={`Move ${item.title}`} />
      </span>
      {onGo ? (
        <button onClick={onGo} className="min-w-0 flex-1 text-left" aria-label={`Go to ${item.title}`}>
          {content}
        </button>
      ) : (
        <span className="min-w-0 flex-1">{content}</span>
      )}
      <button onClick={() => g.setEditing(item)} className="icon-btn self-center" aria-label="Edit">✏️</button>
      <button onClick={() => g.deleteItem(item)} className="icon-btn self-center" aria-label="Delete">🗑️</button>
    </li>
  );
}
