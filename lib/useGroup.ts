"use client";
import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/lib/supabase";
import { useDialogs } from "@/components/Dialogs";
import { DATA_CHANGED, useUndo } from "@/components/Undo";
import { isDuplicate } from "@/lib/duplicates";
import { sortItems } from "@/lib/sortItems";
import { COLORS } from "@/helpers/colors";
import type { Group, Item, Section } from "@/lib/types";

type LoadResult =
  | { kind: "ready"; group: Group; sections: Section[]; items: Item[] }
  | { kind: "missing" }
  | { kind: "error"; message: string };

/** Reads a group with its sections and items from the database. */
async function fetchGroup(groupId: string): Promise<LoadResult> {
  const { data: group, error } = await supabase.from("groups").select("*").eq("id", groupId).maybeSingle();
  if (error || !group) return { kind: "missing" }; // wrong id in the URL, or the group was deleted

  const { data: sections, error: e1 } = await supabase
    .from("sections").select("*").eq("group_id", groupId).order("position");
  if (e1) return { kind: "error", message: e1.message };

  let items: Item[] = [];
  if (sections.length > 0) {
    const { data, error: e2 } = await supabase
      .from("items").select("*").in("section_id", sections.map((s) => s.id));
    if (e2) return { kind: "error", message: e2.message };
    items = data;
  }
  return { kind: "ready", group, sections, items };
}

type SectionPatch = Partial<Pick<Section, "name" | "color" | "sort" | "position">>;

const maxPosition = (list: { position: number }[]) =>
  list.reduce((max, x) => Math.max(max, x.position), 0);

/**
 * Everything about one group: its data plus all actions.
 * Both the grid page and the section page use this, so the logic lives in one place.
 */
export function useGroup(groupId: string) {
  const ask = useDialogs();
  const offerUndo = useUndo();

  const [group, setGroup] = useState<Group | null>(null);
  const [sections, setSections] = useState<Section[]>([]);
  const [items, setItems] = useState<Item[]>([]);
  const [status, setStatus] = useState<"loading" | "ready" | "missing">("loading");
  const [moving, setMoving] = useState<Item | null>(null);
  const [dupe, setDupe] = useState<{ original: Item; added: Item } | null>(null);

  // fetching and putting into state are separate: React's rules want setState
  // only in callbacks (.then), not directly in an effect
  const load = useCallback(() =>
    fetchGroup(groupId).then((r) => {
      if (r.kind === "error") return alert(r.message);
      if (r.kind === "missing") return setStatus("missing");
      setGroup(r.group);
      setSections(r.sections);
      setItems(r.items);
      setStatus("ready");
    }), [groupId]);

  useEffect(() => {
    load();
    // reload when an undo happened somewhere
    window.addEventListener(DATA_CHANGED, load);
    return () => window.removeEventListener(DATA_CHANGED, load);
  }, [load]);

  // ---------- reading ----------

  /** A section's items in the order you see them (its own sort mode). */
  function itemsIn(sectionId: string) {
    const section = sections.find((s) => s.id === sectionId);
    return sortItems(items.filter((i) => i.section_id === sectionId), section?.sort ?? "custom");
  }

  function sectionOf(item: Item) {
    return sections.find((s) => s.id === item.section_id);
  }

  // ---------- sections ----------

  async function addSection(rawName: string) {
    const name = rawName.trim();
    if (!name) return;
    const { error } = await supabase.from("sections").insert({
      name,
      group_id: groupId,
      position: maxPosition(sections) + 1,
      color: COLORS[sections.length % COLORS.length],
    });
    if (error) return alert(error.message);
    load();
  }

  /** Changes name / colour / sort / position. Updates the screen first, then the database. */
  async function updateSection(section: Section, patch: SectionPatch) {
    setSections((prev) =>
      prev.map((s) => (s.id === section.id ? { ...s, ...patch } : s))
          .sort((a, b) => a.position - b.position));
    const { error } = await supabase.from("sections").update(patch).eq("id", section.id);
    if (error) {
      alert(error.message);
      load(); // put the screen back to what the database really has
    }
  }

  async function renameSection(section: Section) {
    const name = (await ask.prompt("Rename section", section.name))?.trim();
    if (name && name !== section.name) updateSection(section, { name });
  }

  /** Returns true if it was deleted. The caller navigates away, so no reload here. */
  async function removeSection(section: Section) {
    const sectionItems = items.filter((i) => i.section_id === section.id);
    const ok = await ask.confirm(
      `Delete “${section.name}” and its ${sectionItems.length} item(s)?`, { danger: true });
    if (!ok) return false;

    const { error } = await supabase.from("sections").delete().eq("id", section.id);
    if (error) {
      alert(error.message);
      return false;
    }
    offerUndo(`Deleted “${section.name}”`, async () => {
      const { error } = await supabase.from("sections").insert(section);
      if (error) return alert(error.message);
      if (sectionItems.length > 0) {
        const { error: e2 } = await supabase.from("items").insert(sectionItems);
        if (e2) alert(e2.message);
      }
    });
    return true;
  }

  /** Drag & drop: put `fromId` where `toId` is. Only the moved section gets a new position. */
  function reorderSections(fromId: string, toId: string) {
    const from = sections.findIndex((s) => s.id === fromId);
    const to = sections.findIndex((s) => s.id === toId);
    if (from < 0 || to < 0 || from === to) return;

    const next = [...sections];
    const [moved] = next.splice(from, 1);
    next.splice(to, 0, moved);

    // halfway between the new neighbours, same trick as with items
    const before = next[to - 1];
    const after = next[to + 1];
    const position =
      before && after ? (before.position + after.position) / 2
      : before ? before.position + 1
      : after ? after.position - 1
      : 0;

    updateSection(moved, { position });
  }

  // ---------- items ----------

  async function addItem(sectionId: string, rawTitle: string) {
    const title = rawTitle.trim();
    if (!title) return;

    // the first matching item, in the order you see things on screen
    const ordered = sections.flatMap((s) => itemsIn(s.id));
    const original = ordered.find((i) => isDuplicate(i.title, title));

    let targetSection = sectionId;
    let position = maxPosition(items.filter((i) => i.section_id === sectionId)) + 1;

    if (original) {
      targetSection = original.section_id;
      const byPosition = sortItems(items.filter((i) => i.section_id === original.section_id), "custom");
      const next = byPosition[byPosition.indexOf(original) + 1];
      position = next ? (original.position + next.position) / 2 : original.position + 1;
    }

    const { data, error } = await supabase
      .from("items")
      .insert({ title, section_id: targetSection, position, duplicate_of: original?.id ?? null })
      .select("*")
      .single();
    if (error) return alert(error.message);

    if (original) setDupe({ original, added: data });
    load();
  }

  async function renameItem(item: Item) {
    const title = (await ask.prompt("Rename", item.title))?.trim();
    if (!title || title === item.title) return;
    const clash = items.find((i) => i.id !== item.id && isDuplicate(i.title, title));
    if (clash && !(await ask.confirm(`There's already “${clash.title}”. Rename anyway?`))) return;

    const { error } = await supabase.from("items").update({ title }).eq("id", item.id);
    if (error) return alert(error.message);
    offerUndo(`Renamed to “${title}”`, async () => {
      const { error } = await supabase.from("items").update({ title: item.title }).eq("id", item.id);
      if (error) alert(error.message);
    });
    load();
  }

  async function deleteItem(item: Item) {
    const { error } = await supabase.from("items").delete().eq("id", item.id);
    if (error) return alert(error.message);
    setDupe(null);
    offerUndo(`Deleted “${item.title}”`, async () => {
      const { error } = await supabase.from("items").insert(item);
      if (error) alert(error.message);
    });
    load();
  }

  async function moveItem(item: Item, targetId: string) {
    const position = maxPosition(items.filter((i) => i.section_id === targetId)) + 1;
    const { error } = await supabase
      .from("items").update({ section_id: targetId, position }).eq("id", item.id);
    if (error) return alert(error.message);
    setMoving(null);
    const target = sections.find((s) => s.id === targetId);
    offerUndo(`Moved to ${target?.name ?? "another section"}`, async () => {
      const { error } = await supabase
        .from("items").update({ section_id: item.section_id, position: item.position }).eq("id", item.id);
      if (error) alert(error.message);
    });
    load();
  }

  function onTick(item: Item) {
    const others = sections.filter((s) => s.id !== item.section_id);
    if (others.length === 0) return;
    if (others.length === 1) return moveItem(item, others[0].id);
    setMoving(item);
  }

  return {
    status, group, sections, items, moving, dupe,
    itemsIn, sectionOf,
    addSection, updateSection, renameSection, removeSection, reorderSections,
    addItem, renameItem, deleteItem, moveItem, onTick,
    setMoving, setDupe,
  };
}

export type GroupData = ReturnType<typeof useGroup>;
