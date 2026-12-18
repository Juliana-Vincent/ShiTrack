"use client";
import type { Item, Section } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

/** One row: checkbox, title, rename, delete. `badge` = show which section it's in. */
export default function ItemRow({ g, item, badge }: { g: GroupData; item: Item; badge?: Section }) {
  const isDupe = g.dupe && (item.id === g.dupe.original.id || item.id === g.dupe.added.id);

  return (
    <li className={`flex min-h-11 items-center gap-3 rounded-lg px-2 ${isDupe ? "bg-[#f9e2a6] text-[#3d342c]" : ""}`}>
      <input type="checkbox" checked={false} onChange={() => g.onTick(item)} aria-label={`Move ${item.title}`} />
      <span className="flex-1">
        {item.title}
        {badge && (
          <span className="section-card ml-2 inline-block rounded-full border border-l-4 px-2 text-xs whitespace-nowrap"
            style={{ "--section": badge.color } as React.CSSProperties}>
            in {badge.name}
          </span>
        )}
      </span>
      <button onClick={() => g.renameItem(item)} className="icon-btn" aria-label="Rename">✏️</button>
      <button onClick={() => g.deleteItem(item)} className="icon-btn" aria-label="Delete">🗑️</button>
    </li>
  );
}
