"use client";
import Link from "next/link";
import { useEffect, useState } from "react";
import { supabase } from "@/lib/supabase";
import { useDialogs } from "@/components/Dialogs";
import type { Group } from "@/lib/types";

export default function Groups() {
  const ask = useDialogs();
  const [groups, setGroups] = useState<Group[]>([]);
  const [name, setName] = useState("");

  function load() {
    supabase.from("groups").select("id, name, position").order("position")
      .then(({ data, error }) => {
        if (error) alert(error.message);
        else setGroups(data);
      });
  }

  useEffect(() => { load(); }, []);

  async function addGroup(e: React.FormEvent) {
    e.preventDefault();
    const trimmed = name.trim();
    if (!trimmed) return;
    const lastPos = groups.at(-1)?.position ?? 0;
    const { error } = await supabase.from("groups").insert({ name: trimmed, position: lastPos + 1 });
    if (error) return alert(error.message);
    setName("");
    load();
  }

  async function renameGroup(g: Group) {
    const newName = (await ask.prompt("Rename group", g.name))?.trim();
    if (!newName || newName === g.name) return;
    const { error } = await supabase.from("groups").update({ name: newName }).eq("id", g.id);
    if (error) return alert(error.message);
    load();
  }

  async function removeGroup(g: Group) {
    if (!(await ask.confirm(`Delete “${g.name}” with ALL its sections and items?`, { danger: true }))) return;
    const { error } = await supabase.from("groups").delete().eq("id", g.id);
    if (error) return alert(error.message);
    load();
  }

  return (
    <main className="mx-auto max-w-xl px-4 pt-6 pb-28">
      <div className="mb-6 flex items-center justify-between">
        <h1 className="text-3xl font-bold">Groups</h1>
        <button onClick={() => supabase.auth.signOut()} className="btn">Log out</button>
      </div>

      <ul className="mb-4 flex flex-col gap-3">
        {groups.map((g) => (
          <li key={g.id} className="flex items-center gap-1 rounded-2xl border bg-surface p-2">
            <Link href={`/g/${g.id}`} className="flex min-h-11 flex-1 items-center px-3 text-lg font-bold">
              {g.name}
            </Link>
            <button onClick={() => renameGroup(g)} className="icon-btn" aria-label="Rename group">✏️</button>
            <button onClick={() => removeGroup(g)} className="icon-btn" aria-label="Delete group">🗑️</button>
          </li>
        ))}
      </ul>

      <form onSubmit={addGroup} className="flex gap-2">
        <input placeholder="New group, e.g. Movies" value={name}
          onChange={(e) => setName(e.target.value)} className="field" />
        <button className="btn btn-primary">Add</button>
      </form>
    </main>
  );
}
