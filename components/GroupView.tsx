"use client";
import { useEffect, useState } from "react";
import { supabase } from "@/lib/supabase";
import { isDuplicate, normalize } from "@/lib/duplicates";
import { COLORS } from "@/helpers/colors";
import Modal from "@/components/Modal";
import { useDialogs } from "@/components/Dialogs";

type Group = { id: string; name: string };
type Section = { id: string; name: string; color: string; position: number };
type Item = { id: string; section_id: string; title: string; position: number };
type Undo = { label: string; run: () => Promise<void> };

export default function GroupView({ group, onBack }: { group: Group; onBack: () => void }) {
  const [sections, setSections] = useState<Section[]>([]);
  const [items, setItems] = useState<Item[]>([]);
  const [newSection, setNewSection] = useState("");
  const [drafts, setDrafts] = useState<Record<string, string>>({}); // "add item" text, one per section
  const [moving, setMoving] = useState<Item | null>(null);          // item waiting for a target section
  const [dupe, setDupe] = useState<{ original: Item; added: Item } | null>(null);
  const [colorFor, setColorFor] = useState<string | null>(null);
  const [undo, setUndo] = useState<Undo | null>(null);
  const [query, setQuery] = useState("");
  const ask = useDialogs();

  useEffect(() => {
    if (!undo) return;
    const t = setTimeout(() => setUndo(null), 6000);
    return () => clearTimeout(t);
  }, [undo]);

  async function runUndo() {
    if (!undo) return;
    const u = undo;
    setUndo(null);
    await u.run();
    load();
  }

  async function load() {
    const { data: secs, error } = await supabase
      .from("sections").select("*")
      .eq("group_id", group.id).order("position");
    if (error) return alert(error.message);
    setSections(secs);

    if (secs.length === 0) return setItems([]);
    const { data: its, error: e2 } = await supabase
      .from("items").select("*")
      .in("section_id", secs.map((s) => s.id)).order("position");
    if (e2) return alert(e2.message);
    setItems(its);
  }

  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(() => { load(); }, [group.id]);

  async function addSection(e: React.FormEvent) {
    e.preventDefault();
    const name = newSection.trim();
    if (!name) return;
    const lastPos = sections.at(-1)?.position ?? 0;
    const { error } = await supabase.from("sections")
      .insert({ name, group_id: group.id, position: lastPos + 1,
          color: COLORS[sections.length % COLORS.length] });
    if (error) return alert(error.message);
    setNewSection("");
    load();
  }

    async function addItem(e: React.FormEvent, sectionId: string) {
    e.preventDefault();
    const title = (drafts[sectionId] ?? "").trim();
    if (!title) return;

    // items in the order you see them on screen (section by section)
    const ordered = sections.flatMap((s) => items.filter((i) => i.section_id === s.id));
    const original = ordered.find((i) => isDuplicate(i.title, title));

    let targetSection = sectionId;
    let position: number;

    if (original) {
      // put it right after the original: halfway between it and the next row
      const sameSection = items.filter((i) => i.section_id === original.section_id);
      const next = sameSection[sameSection.indexOf(original) + 1];
      targetSection = original.section_id;
      position = next ? (original.position + next.position) / 2 : original.position + 1;
    } else {
      const last = items.filter((i) => i.section_id === sectionId).at(-1);
      position = (last?.position ?? 0) + 1;
    }

    const { data, error } = await supabase.from("items")
      .insert({ title, section_id: targetSection, position })
      .select("id, section_id, title, position") // return the new row so we know its id
      .single();
    if (error) return alert(error.message);

    setDrafts({ ...drafts, [sectionId]: "" });
    if (original) setDupe({ original, added: data });
    load();
  }

  async function moveItem(item: Item, targetId: string) {
    const lastPos = items.filter((i) => i.section_id === targetId).at(-1)?.position ?? 0;
    const { error } = await supabase.from("items")
      .update({ section_id: targetId, position: lastPos + 1 }).eq("id", item.id);
    if (error) return alert(error.message);
    setMoving(null);
    // `item` still holds the OLD section and position → that's what we restore
    setUndo({
      label: `Moved “${item.title}”`,
      run: async () => {
        const { error } = await supabase.from("items")
          .update({ section_id: item.section_id, position: item.position }).eq("id", item.id);
        if (error) alert(error.message);
      },
    });
    load();
  }

  async function deleteItem(item: Item) {
    const { error } = await supabase.from("items").delete().eq("id", item.id);
    if (error) return alert(error.message);
    setDupe(null);
    setUndo({
      label: `Deleted “${item.title}”`,
      run: async () => {
        const { error } = await supabase.from("items").insert(item); // same id, same position
        if (error) alert(error.message);
      },
    });
    load();
  }

  async function renameItem(item: Item) {
    const title = (await ask.prompt("Rename", item.title))?.trim();

    if (!title || title === item.title) return;
    const clash = items.find((i) => i.id !== item.id && isDuplicate(i.title, title));
    if (clash && !(await ask.confirm(`There's already “${clash.title}”. Rename anyway?`))) return;

    const { error } = await supabase.from("items").update({ title }).eq("id", item.id);
    if (error) return alert(error.message);
    setUndo({
      label: `Renamed to “${title}”`,
      run: async () => {
        const { error } = await supabase.from("items").update({ title: item.title }).eq("id", item.id);
        if (error) alert(error.message);
      },
    });
    load();
  }

  async function renameSection(s: Section) {
    const name = (await ask.prompt("Rename section", s.name))?.trim();
    if (!name || name === s.name) return;
    const { error } = await supabase.from("sections").update({ name }).eq("id", s.id);
    if (error) return alert(error.message);
    load();
  }

  async function removeSection(s: Section) {
    const sectionItems = items.filter((i) => i.section_id === s.id);
    if (!(await ask.confirm(`Delete “${s.name}” and its ${sectionItems.length} item(s)?`, { danger: true }))) return;
    const { error } = await supabase.from("sections").delete().eq("id", s.id);
    if (error) return alert(error.message);
    setUndo({
      label: `Deleted “${s.name}”`,
      run: async () => {
        // section first, then its items (items need the section to exist)
        const { error } = await supabase.from("sections").insert(s);
        if (error) return alert(error.message);
        if (sectionItems.length) {
          const { error: e2 } = await supabase.from("items").insert(sectionItems);
          if (e2) alert(e2.message);
        }
      },
    });
    load();
  }

  async function setColor(s: Section, color: string) {
    setColorFor(null);
    const { error } = await supabase.from("sections").update({ color }).eq("id", s.id);
    if (error) return alert(error.message);
    load();
  }

  function onTick(item: Item) {
    const others = sections.filter((s) => s.id !== item.section_id);
    if (others.length === 0) return;                         // nowhere to move
    if (others.length === 1) return moveItem(item, others[0].id); // only one option → move directly
    setMoving(item);                                          // 2+ options → let the user pick
  }

  return (
    <main className="mx-auto max-w-xl px-4 pb-28">
      <header className="sticky top-0 z-10 -mx-4 mb-4 bg-bg/90 px-4 pt-4 pb-3 backdrop-blur">
        <div className="mb-3 flex items-center gap-2">
          <button onClick={onBack} className="icon-btn" aria-label="Back">←</button>
          <h1 className="flex-1 truncate text-2xl font-bold">{group.name}</h1>
        </div>
        <input type="search" placeholder="Search…" value={query}
          onChange={(e) => setQuery(e.target.value)} className="field" />
      </header>

      {sections.map((s) => {
        const q = normalize(query);
        const shown = items.filter((i) => i.section_id === s.id && normalize(i.title).includes(q));
        if (q && shown.length === 0) return null;

        return (
          <section key={s.id} className="section-card mb-4 rounded-2xl border border-l-4 p-4"
            style={{ "--section": s.color } as React.CSSProperties}>

            <div className="mb-2 flex items-center gap-1">
              <button onClick={() => setColorFor(colorFor === s.id ? null : s.id)}
                className="icon-btn opacity-100" aria-label="Change colour">
                <span className="h-5 w-5 rounded-full border" style={{ backgroundColor: s.color }} />
              </button>
              <h2 className="flex-1 font-bold">
                {s.name} <span className="text-sm font-normal text-muted">{shown.length}</span>
              </h2>
              <button onClick={() => renameSection(s)} className="icon-btn" aria-label="Rename section">✏️</button>
              <button onClick={() => removeSection(s)} className="icon-btn" aria-label="Delete section">🗑️</button>
            </div>

            {colorFor === s.id && (
              <div className="mb-3 flex flex-wrap gap-2">
                {COLORS.map((c) => (
                  <button key={c} onClick={() => setColor(s, c)} aria-label={`Colour ${c}`}
                    className={`h-8 w-8 rounded-full border ${c === s.color ? "ring-2 ring-fg ring-offset-2 ring-offset-bg" : ""}`}
                    style={{ backgroundColor: c }} />
                ))}
              </div>
            )}

            <ul className="mb-3 flex flex-col">
              {shown.map((i) => {
                const isDupe = dupe && (i.id === dupe.original.id || i.id === dupe.added.id);
                return (
                  <li key={i.id}
                    className={`flex min-h-11 items-center gap-3 rounded-lg px-2 ${isDupe ? "bg-[#f9e2a6] text-[#3d342c]" : ""}`}>
                    <input type="checkbox" checked={false} onChange={() => onTick(i)} aria-label={`Move ${i.title}`} />
                    <span className="flex-1">{i.title}</span>
                    <button onClick={() => renameItem(i)} className="icon-btn" aria-label="Rename">✏️</button>
                    <button onClick={() => deleteItem(i)} className="icon-btn" aria-label="Delete">🗑️</button>
                  </li>
                );
              })}
            </ul>

            <form onSubmit={(e) => addItem(e, s.id)} className="flex gap-2">
              <input placeholder="Add…" value={drafts[s.id] ?? ""}
                onChange={(e) => setDrafts({ ...drafts, [s.id]: e.target.value })}
                className="field" />
              <button className="btn btn-primary" aria-label="Add item">+</button>
            </form>
          </section>
        );
      })}

      <form onSubmit={addSection} className="flex gap-2">
        <input placeholder="New section, e.g. Unwatched" value={newSection}
          onChange={(e) => setNewSection(e.target.value)} className="field" />
        <button className="btn btn-primary">Add</button>
      </form>

      {moving && (
        <Modal onClose={() => setMoving(null)}>
          <p className="mb-4 font-bold">Move “{moving.title}” to:</p>
          <div className="flex flex-col gap-2">
            {sections.filter((s) => s.id !== moving.section_id).map((s) => (
              <button key={s.id} onClick={() => moveItem(moving, s.id)}
                className="section-card btn border-l-4 text-left"
                style={{ "--section": s.color } as React.CSSProperties}>
                {s.name}
              </button>
            ))}
            <button onClick={() => setMoving(null)} className="btn">Cancel</button>
          </div>
        </Modal>
      )}

      {dupe && (
        <Modal onClose={() => setDupe(null)}>
          <p className="mb-4">
            There’s already such an entry: <b>“{dupe.original.title}”</b> in{" "}
            <b>{sections.find((s) => s.id === dupe.original.section_id)?.name}</b>.
            Do you want to delete one of them?
          </p>
          <div className="flex flex-col gap-2">
            <button onClick={() => deleteItem(dupe.added)} className="btn btn-danger text-left">
              Delete new “{dupe.added.title}”
            </button>
            <button onClick={() => deleteItem(dupe.original)} className="btn btn-danger text-left">
              Delete old “{dupe.original.title}”
            </button>
            <button onClick={() => setDupe(null)} className="btn">Keep both</button>
          </div>
        </Modal>
      )}

      {undo && (
        <div className="fixed bottom-[calc(1rem+env(safe-area-inset-bottom))] left-1/2 z-40 flex -translate-x-1/2 items-center gap-4 rounded-xl bg-fg px-4 py-2 text-bg shadow-lg">
          <span>{undo.label}</span>
          <button onClick={runUndo} className="font-bold underline">Undo</button>
        </div>
      )}
    </main>
  );
}