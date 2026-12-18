"use client";
import { createContext, useContext, useState } from "react";
import Modal from "@/components/Modal";

type Req =
  | { kind: "prompt"; title: string; resolve: (v: string | null) => void }
  | { kind: "confirm"; title: string; danger?: boolean; resolve: (v: boolean) => void };

type Api = {
  prompt: (title: string, value?: string) => Promise<string | null>;
  confirm: (title: string, opts?: { danger?: boolean }) => Promise<boolean>;
};

const DialogContext = createContext<Api | null>(null);

export function useDialogs() {
  const api = useContext(DialogContext);
  if (!api) throw new Error("useDialogs must be used inside <DialogProvider>");
  return api;
}

export function DialogProvider({ children }: { children: React.ReactNode }) {
  const [req, setReq] = useState<Req | null>(null);
  const [text, setText] = useState("");

  const api: Api = {
    prompt: (title, value = "") =>
      new Promise((resolve) => { setText(value); setReq({ kind: "prompt", title, resolve }); }),
    confirm: (title, opts) =>
      new Promise((resolve) => setReq({ kind: "confirm", title, danger: opts?.danger, resolve })),
  };

  // ok = true → Save/OK, false → Cancel/Esc/click outside
  function close(ok: boolean) {
    if (!req) return;
    if (req.kind === "prompt") req.resolve(ok ? text : null);
    else req.resolve(ok);
    setReq(null);
  }

  return (
    <DialogContext.Provider value={api}>
      {children}
      {req && (
        <Modal onClose={() => close(false)}>
          <form onSubmit={(e) => { e.preventDefault(); close(true); }}>
            <p className="mb-4 font-bold">{req.title}</p>
            {req.kind === "prompt" && (
              <input autoFocus value={text} onChange={(e) => setText(e.target.value)}
                className="field mb-4" />
            )}
            <div className="flex justify-end gap-2">
              <button type="button" onClick={() => close(false)} className="btn">Cancel</button>
              <button className={req.kind === "confirm" && req.danger ? "btn btn-danger" : "btn btn-primary"}>
                {req.kind === "prompt" ? "Save" : "OK"}
              </button>
            </div>
          </form>
        </Modal>
      )}
    </DialogContext.Provider>
  );
}