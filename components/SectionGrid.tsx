"use client";
import { useRouter } from "next/navigation";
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
  const sensors = useSensors(
    useSensor(MouseSensor, { activationConstraint: { distance: 8 } }),               // Mac: drag after moving 8 px
    useSensor(TouchSensor, { activationConstraint: { delay: 250, tolerance: 5 } }),  // iPhone: long-press, then drag
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  );

  function onDragEnd(e: DragEndEvent) {
    if (e.over) g.reorderSections(String(e.active.id), String(e.over.id));
  }

  return (
    <DndContext sensors={sensors} collisionDetection={closestCenter} onDragEnd={onDragEnd}>
      <SortableContext items={g.sections.map((s) => s.id)} strategy={rectSortingStrategy}>
        <ul className="grid grid-cols-2 gap-3 sm:grid-cols-3">
          {g.sections.map((s) => (
            <SectionCard key={s.id} section={s} count={g.items.filter((i) => i.section_id === s.id).length} />
          ))}
        </ul>
      </SortableContext>
    </DndContext>
  );
}

function SectionCard({ section, count }: { section: Section; count: number }) {
  const router = useRouter();
  const { attributes, listeners, setNodeRef, transform, transition, isDragging } =
    useSortable({ id: section.id });

  // Not a <Link>: after a drag, dnd-kit stops the click from reaching React,
  // but the browser would still follow an <a href>. A plain element + router.push
  // means "no click handler ran" = "nothing opens".
  const open = () => router.push(`/g/${section.group_id}/s/${section.id}`);

  return (
    <li ref={setNodeRef} {...attributes} {...listeners}
      role="link"
      onClick={open}
      onKeyDown={(e) => {
        if (e.key === "Enter") open();
        else listeners?.onKeyDown?.(e); // Space / arrows still drag with the keyboard
      }}
      style={{
        "--section": section.color,
        transform: CSS.Transform.toString(transform),
        transition,
      } as React.CSSProperties}
      className={`section-card flex min-h-24 cursor-pointer touch-manipulation flex-col justify-between gap-2 rounded-2xl border border-l-4 p-4 select-none [-webkit-touch-callout:none] ${
        isDragging ? "relative z-10 scale-105 shadow-xl" : ""}`}>
      <span className="font-bold break-words">{section.name}</span>
      <span className="text-sm text-muted">{count} {count === 1 ? "item" : "items"}</span>
    </li>
  );
}
