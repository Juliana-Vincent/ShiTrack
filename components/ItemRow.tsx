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
