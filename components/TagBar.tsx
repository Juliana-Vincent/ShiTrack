"use client";
import TagChip from "@/components/TagChip";
import { splitTags } from "@/lib/tags";
import type { GroupData } from "@/lib/useGroup";

/** All of the group's tags as ovals. Tap = add to / remove from the search. */
export default function TagBar({ g, query, setQuery }:
  { g: GroupData; query: string; setQuery: (q: string) => void }) {

  if (g.tags.length === 0) return null;
  const { text, tags: active } = splitTags(query);

  function toggle(name: string) {
    const next = active.includes(name) ? active.filter((t) => t !== name) : [...active, name];
    const q = [text, ...next.map((t) => `#${t}`)].filter(Boolean).join(" ");
    setQuery(q ? q + " " : "");
  }

  return (
    // scrolls sideways when there are many tags
    <div className="-mx-4 mt-2 flex gap-2 overflow-x-auto px-4 py-1.5 [scrollbar-width:none]">
      {g.tags.map((t) => (
        <button key={t.id} type="button" onClick={() => toggle(t.name)} aria-pressed={active.includes(t.name)}
          className="shrink-0">
          <TagChip tag={t} active={active.includes(t.name)} />
        </button>
      ))}
      <button type="button" onClick={() => g.setManagingTags(true)}
        className="inline-flex min-h-9 shrink-0 items-center rounded-full border border-dashed bg-surface px-3 text-sm">
        ⚙ Tags
      </button>
    </div>
  );
}
