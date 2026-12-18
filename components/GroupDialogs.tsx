"use client";
import { useState } from "react";
import Modal from "@/components/Modal";
import { isDuplicate } from "@/lib/duplicates";
import { NOTE_MAX, type Item } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

/** The "move to…", "duplicate found" and "edit" dialogs, shared by both pages. */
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
    </>
  );
}

function EditItemDialog({ g, item }: { g: GroupData; item: Item }) {
  const [title, setTitle] = useState(item.title);
  const [note, setNote] = useState(item.note ?? "");

  // live warning instead of a second popup on Save
  const clash = title.trim() !== "" && title.trim() !== item.title
    ? g.items.find((i) => i.id !== item.id && isDuplicate(i.title, title))
    : undefined;

  return (
    <Modal onClose={() => g.setEditing(null)}>
      <form onSubmit={(e) => { e.preventDefault(); g.saveItem(item, title, note); }}>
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

        <div className="mt-5 flex justify-end gap-2">
          <button type="button" onClick={() => g.setEditing(null)} className="btn">Cancel</button>
          <button className="btn btn-primary">Save</button>
        </div>
      </form>
    </Modal>
  );
}
