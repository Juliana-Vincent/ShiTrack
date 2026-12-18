"use client";
import { useState } from "react";
import Modal from "@/components/Modal";
import TagChip from "@/components/TagChip";
import HashtagInput from "@/components/HashtagInput";
import { isDuplicate } from "@/lib/duplicates";
import { splitTags } from "@/lib/tags";
import { COLORS } from "@/helpers/colors";
import { NOTE_MAX, TAG_MAX, type Item, type Tag } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

/** The "move to…", "duplicate found", "edit" and "manage tags" dialogs, shared by both pages. */
export default function GroupDialogs({ g }: { g: GroupData }) {
  const { moving, dupe, editing } = g;

  return (
    <>
      {moving && (
        <Modal onClose={() => g.setMoving(null)}>
          <p className="mb-4 font-bold">Move “{moving.title}” to:</p>
          <div className="flex flex-col gap-2">
            {g.sections.filter((s) => s.id !== moving.section_id).map((s) => (
              <button key={s.id} onClick={() => g.moveItem(moving, s.id)}
                className="section-card btn border-l-4 text-left"
                style={{ "--section": s.color } as React.CSSProperties}>
                {s.name}
              </button>
            ))}
            <button onClick={() => g.setMoving(null)} className="btn">Cancel</button>
          </div>
        </Modal>
      )}

      {dupe && (
        <Modal onClose={() => g.setDupe(null)}>
          <p className="mb-4">
            There’s already such an entry: <b>“{dupe.original.title}”</b> in{" "}
            <b>{g.sectionOf(dupe.original)?.name}</b>. The new one was put right after it.
            Do you want to delete one of them?
          </p>
          <div className="flex flex-col gap-2">
            <button onClick={() => g.deleteItem(dupe.added)} className="btn btn-danger text-left">
              Delete new “{dupe.added.title}”
            </button>
            <button onClick={() => g.deleteItem(dupe.original)} className="btn btn-danger text-left">
              Delete old “{dupe.original.title}”
            </button>
            <button onClick={() => g.setDupe(null)} className="btn">Keep both</button>
          </div>
        </Modal>
      )}

      {/* key = item id → the form starts fresh for each item */}
      {editing && <EditItemDialog key={editing.id} g={g} item={editing} />}

      {g.managingTags && <ManageTagsDialog g={g} />}
    </>
  );
}

function EditItemDialog({ g, item }: { g: GroupData; item: Item }) {
  const [title, setTitle] = useState(item.title);
  const [note, setNote] = useState(item.note ?? "");
  const [tagText, setTagText] = useState(
    g.tagsOf(item).map((t) => `#${t.name}`).join(" ") + (item.tag_ids.length ? " " : ""));

  // live warning instead of a second popup on Save
  const clash = title.trim() !== "" && title.trim() !== item.title
    ? g.items.find((i) => i.id !== item.id && isDuplicate(i.title, title))
    : undefined;

  const tagNames = splitTags(tagText).tags;
  const tooMany = tagNames.length > TAG_MAX;

  return (
    <Modal onClose={() => g.setEditing(null)}>
      <form onSubmit={(e) => { e.preventDefault(); if (!tooMany) g.saveItem(item, title, note, tagText); }}>
        <p className="mb-4 font-bold">Edit</p>

        <label htmlFor="edit-title" className="mb-1 block text-sm text-muted">Title</label>
        <input id="edit-title" autoFocus required value={title}
          onChange={(e) => setTitle(e.target.value)} className="field" />
        {clash && (
          <p className="mt-1 text-sm">⚠️ There’s already “{clash.title}” in {g.sectionOf(clash)?.name}.</p>
        )}

        <div className="mt-4 mb-1 flex justify-between text-sm text-muted">
          <label htmlFor="edit-note">Note</label>
          <span aria-live="polite">{note.length}/{NOTE_MAX}</span>
        </div>
        <input id="edit-note" value={note} maxLength={NOTE_MAX} placeholder="e.g. watch with subtitles"
          onChange={(e) => setNote(e.target.value)} className="field" />

        <div className="mt-4 mb-1 flex justify-between text-sm text-muted">
          <label htmlFor="edit-tags">Tags</label>
          <span aria-live="polite" className={tooMany ? "font-bold text-fg" : ""}>
            {tagNames.length}/{TAG_MAX}{tooMany ? " — too many" : ""}
          </span>
        </div>
        <HashtagInput id="edit-tags" value={tagText} onChange={setTagText} tags={g.tags}
          placeholder="#thriller #2010s" autoCapitalize="none" className="field" />

        {/* preview: existing tags in their colour, new ones dashed */}
        {tagNames.length > 0 && (
          <div className="mt-2 flex flex-wrap gap-1">
            {tagNames.map((name) => {
              const existing = g.tags.find((t) => t.name === name);
              return existing
                ? <TagChip key={name} tag={existing} small />
                : <span key={name} className="rounded-full border border-dashed px-2 text-xs leading-5">#{name} · new</span>;
            })}
          </div>
        )}

        <div className="mt-5 flex justify-end gap-2">
          <button type="button" onClick={() => g.setEditing(null)} className="btn">Cancel</button>
          <button disabled={tooMany} className="btn btn-primary disabled:opacity-50">Save</button>
        </div>
      </form>
    </Modal>
  );
}

function ManageTagsDialog({ g }: { g: GroupData }) {
  return (
    <Modal onClose={() => g.setManagingTags(false)}>
      <p className="mb-1 font-bold">Tags</p>
      <p className="mb-4 text-sm text-muted">Colour and name apply to every item with the tag.</p>
      <ul className="-mx-1 flex max-h-[60vh] flex-col gap-1 overflow-y-auto px-1">
        {g.tags.map((t) => <ManageTagRow key={t.id} g={g} tag={t} />)}
      </ul>
      <button onClick={() => g.setManagingTags(false)} className="btn mt-4 w-full">Done</button>
    </Modal>
  );
}

function ManageTagRow({ g, tag }: { g: GroupData; tag: Tag }) {
  const [name, setName] = useState(tag.name);
  const [error, setError] = useState("");
  const [showColors, setShowColors] = useState(false);
  const count = g.items.filter((i) => i.tag_ids.includes(tag.id)).length;

  async function saveName() {
    const message = await g.updateTag(tag, { name });
    setError(message);
    if (message) setName(tag.name); // put the old name back
  }

  return (
    <li className="rounded-xl border p-2">
      <div className="flex items-center gap-1">
        <button type="button" onClick={() => setShowColors(!showColors)} className="icon-btn opacity-100"
          aria-label={`Change colour of #${tag.name}`}>
          <span className="h-5 w-5 rounded-full border" style={{ backgroundColor: tag.color }} />
        </button>
        <span className="text-muted">#</span>
        <input value={name} aria-label="Tag name" autoCapitalize="none"
          onChange={(e) => setName(e.target.value)}
          onBlur={saveName}
          onKeyDown={(e) => { if (e.key === "Enter") e.currentTarget.blur(); }}
          className="min-h-11 min-w-0 flex-1 rounded-lg bg-transparent px-1" />
        <span className="shrink-0 text-sm text-muted">{count}</span>
        <button type="button" onClick={() => g.deleteTag(tag)} className="icon-btn"
          aria-label={`Delete #${tag.name}`}>🗑️</button>
      </div>

      {error && <p className="px-2 text-sm">⚠️ {error}</p>}

      {showColors && (
        <div className="flex flex-wrap gap-2 p-2">
          {COLORS.map((c) => (
            <button key={c} type="button" aria-label={`Colour ${c}`}
              onClick={() => { g.updateTag(tag, { color: c }); setShowColors(false); }}
              className={`h-8 w-8 rounded-full border ${c === tag.color ? "ring-2 ring-fg ring-offset-2 ring-offset-surface" : ""}`}
              style={{ backgroundColor: c }} />
          ))}
        </div>
      )}
    </li>
  );
}
