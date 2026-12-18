"use client";
import { useState } from "react";
import HashtagInput from "@/components/HashtagInput";
import { splitTags } from "@/lib/tags";
import { NOTE_MAX, TAG_MAX } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

/** Title field (+ inline #tags). 📝 opens Note and Tags fields for the same item. */
export default function AddItemForm({ g, sectionId }: { g: GroupData; sectionId: string }) {
  const [title, setTitle] = useState("");
  const [note, setNote] = useState("");
  const [tags, setTags] = useState("");
  const [more, setMore] = useState(false);

  const tagCount = new Set([...splitTags(title).tags, ...splitTags(tags).tags]).size;

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    // only clear the fields if it was really added (e.g. not cancelled at "too many tags")
    if (await g.addItem(sectionId, title, note, tags)) {
      setTitle("");
      setNote("");
      setTags("");
    }
  }

  return (
    // grid: [title | 📝 | +] on the first row; note + tags sit in the same column as the title
    <form onSubmit={submit} className="mb-3 grid grid-cols-[1fr_auto_auto] gap-2">
        <HashtagInput placeholder="Add… e.g. Drive 2011 #thriller" value={title}
          onChange={setTitle} tags={g.tags} className="field" />
        <button type="button" onClick={() => setMore(!more)} aria-expanded={more} aria-label="Note and tags"
          className={`icon-btn rounded-xl border ${more ? "bg-surface opacity-100" : ""}`}>📝</button>
        <button className="btn btn-primary" aria-label="Add item">+</button>

      {more && (
        <div className="col-start-1 flex flex-col gap-2">
          <div>
            <div className="mb-1 flex justify-between px-1 text-sm text-muted">
              <label htmlFor="add-note">Note</label>
              <span aria-live="polite">{note.length}/{NOTE_MAX}</span>
            </div>
            <input id="add-note" value={note} maxLength={NOTE_MAX} placeholder="e.g. watch with subtitles"
              onChange={(e) => setNote(e.target.value)} className="field" />
          </div>
          <div>
            <div className="mb-1 flex justify-between px-1 text-sm text-muted">
              <label htmlFor="add-tags">Tags</label>
              <span aria-live="polite" className={tagCount > TAG_MAX ? "font-bold text-fg" : ""}>
                {tagCount}/{TAG_MAX}
              </span>
            </div>
            <HashtagInput id="add-tags" value={tags} onChange={setTags} tags={g.tags}
              placeholder="#thriller #2010s" autoCapitalize="none" className="field" />
          </div>
        </div>
      )}
    </form>
  );
}
