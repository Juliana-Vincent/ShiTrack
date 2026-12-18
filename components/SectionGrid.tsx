"use client";
import Link from "next/link";
import { useRef } from "react";
import {
  DndContext, closestCenter, KeyboardSensor, MouseSensor, TouchSensor,
  useSensor, useSensors, type DragEndEvent,
} from "@dnd-kit/core";
import {
  SortableContext, rectSortingStrategy, sortableKeyboardCoordinates, useSortable,
} from "@dnd-kit/sortable";
import { CSS } from "@dnd-kit/utilities";
import type { Section } from "@/lib/types";
import type { GroupData } from "@/lib/useGroup";

export default function SectionGrid({ g }: { g: GroupData }) {
  // a drop also fires a click → remember we just dragged, so the card doesn't open
  const justDragged = useRef(false);
  const lastDragEnd = useRef(0);

  const sensors = useSensors(
    useSensor(MouseSensor, { activationConstraint: { distance: 8 } }),               // Mac: drag after moving 8 px
    useSensor(TouchSensor, { activationConstraint: { delay: 250, tolerance: 5 } }),  // iPhone: long-press, then drag
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  );

  function onDragEnd(e: DragEndEvent) {
    lastDragEnd.current = Date.now();
    if (e.over) g.reorderSections(String(e.active.id), String(e.over.id));
  }

  return (
    <DndContext sensors={sensors} collisionDetection={closestCenter}
      onDragEnd={onDragEnd}
      onDragCancel={() => { lastDragEnd.current = Date.now(); }}>
      <SortableContext items={g.sections.map((s) => s.id)} strategy={rectSortingStrategy}>
        <ul className="grid grid-cols-2 gap-3 sm:grid-cols-3">
          {g.sections.map((s) => (
            <SectionCard key={s.id} section={s} count={g.items.filter((i) => i.section_id === s.id).length}
              onOpenClick={(e) => { if (Date.now() - lastDragEnd.current < 300) e.preventDefault(); }} />
          ))}
        </ul>
      </SortableContext>
    </DndContext>
  );
}

function SectionCard({ section, count, onOpenClick }:
  { section: Section; count: number; onOpenClick: (e: React.MouseEvent) => void }) {

  const { attributes, listeners, setNodeRef, transform, transition, isDragging } =
    useSortable({ id: section.id });

  return (
    <li ref={setNodeRef} {...attributes} {...listeners}
      style={{
        "--section": section.color,
        transform: CSS.Transform.toString(transform),
        transition,
      } as React.CSSProperties}
      className={`section-card touch-manipulation rounded-2xl border border-l-4 select-none ${
        isDragging ? "relative z-10 scale-105 shadow-xl" : ""}`}>
      <Link href={`/g/${section.group_id}/s/${section.id}`} draggable={false} onClick={onOpenClick}
        className="flex min-h-24 flex-col justify-between gap-2 p-4 [-webkit-touch-callout:none]">
        <span className="font-bold break-words">{section.name}</span>
        <span className="text-sm text-muted">{count} {count === 1 ? "item" : "items"}</span>
      </Link>
    </li>
  );
}
