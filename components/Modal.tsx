"use client";
import { useEffect } from "react";

export default function Modal({ onClose, children }: { onClose: () => void; children: React.ReactNode }) {
  // Esc closes the dialog
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => { if (e.key === "Escape") onClose(); };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);

  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/40 p-4 sm:items-center"
      onClick={onClose}>
      <div role="dialog" aria-modal="true"
        className="w-full max-w-sm rounded-2xl border bg-surface p-5 text-fg shadow-xl"
        onClick={(e) => e.stopPropagation()}>
        {children}
      </div>
    </div>
  );
}