"use client";
import { useState } from "react";
import { SORT_LABELS } from "@/lib/sortItems";
import type { SortMode } from "@/lib/types";

/** Themed replacement for <select>: the native dropdown list is drawn by the OS and ignores our colours. */
export default function SortMenu({ value, onChange }: { value: SortMode; onChange: (v: SortMode) => void }) {
  const [open, setOpen] = useState(false);

  function choose(mode: SortMode) {
    onChange(mode);
    setOpen(false);
  }

  return (
    <div className="relative shrink-0" onKeyDown={(e) => { if (e.key === "Escape") setOpen(false); }}>
      <button type="button" onClick={() => setOpen(!open)} aria-haspopup="menu" aria-expanded={open}
        className="field flex w-auto items-center gap-2 bg-surface whitespace-nowrap">
        <span aria-hidden>⇅</span>
        {SORT_LABELS[value]}
      </button>

      {open && (
        <>
          {/* invisible layer behind the menu: clicking anywhere outside closes it */}
          <button type="button" aria-label="Close menu" tabIndex={-1}
            className="fixed inset-0 z-30 cursor-default" onClick={() => setOpen(false)} />

          <ul role="menu" className="absolute right-0 z-40 mt-2 w-52 rounded-xl border bg-surface p-1 text-fg shadow-xl">
            {(Object.keys(SORT_LABELS) as SortMode[]).map((mode) => {
              const selected = mode === value;
              return (
                <li key={mode}>
                  <button type="button" role="menuitemradio" aria-checked={selected} onClick={() => choose(mode)}
                    className={`flex min-h-11 w-full items-center gap-2 rounded-lg px-3 text-left ${
                      selected
                        ? "bg-accent font-bold text-on-accent"
                        : "hover:bg-[color-mix(in_srgb,var(--accent)_25%,transparent)]"
                    }`}>
                    <span className="w-4" aria-hidden>{selected ? "✓" : ""}</span>
                    {SORT_LABELS[mode]}
                  </button>
                </li>
              );
            })}
          </ul>
        </>
      )}
    </div>
  );
}
