"use client";
import { createContext, useCallback, useContext, useEffect, useState } from "react";

type Undo = { label: string; run: () => Promise<void> };
type Offer = (label: string, run: () => Promise<void>) => void;

/** Event that tells open pages to reload their data (fired after an undo). */
export const DATA_CHANGED = "data-changed";

const UndoContext = createContext<Offer | null>(null);

export function useUndo() {
  const offer = useContext(UndoContext);
  if (!offer) throw new Error("useUndo must be used inside <UndoProvider>");
  return offer;
}

// Lives in the layout, so the undo bar survives going to another page
// (e.g. after deleting a section you land on the grid and can still undo).
export function UndoProvider({ children }: { children: React.ReactNode }) {
  const [undo, setUndo] = useState<Undo | null>(null);
  const offer = useCallback<Offer>((label, run) => setUndo({ label, run }), []);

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
    window.dispatchEvent(new Event(DATA_CHANGED));
  }

  return (
    <UndoContext.Provider value={offer}>
      {children}
      {undo && (
        <div className="fixed bottom-[calc(1rem+env(safe-area-inset-bottom))] left-1/2 z-40 flex -translate-x-1/2 items-center gap-4 rounded-xl bg-fg px-4 py-2 text-bg shadow-lg">
          <span>{undo.label}</span>
          <button onClick={runUndo} className="font-bold underline">Undo</button>
        </div>
      )}
    </UndoContext.Provider>
  );
}
