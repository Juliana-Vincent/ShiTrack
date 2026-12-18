"use client";
import { useState } from "react";
import { supabase } from "@/lib/supabase";

export default function Login() {
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [sent, setSent] = useState(false);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  async function sendCode(e: React.FormEvent) {
    e.preventDefault();
    setError("");
    setBusy(true);
    const { error } = await supabase.auth.signInWithOtp({ email });
    setBusy(false);
    if (error) setError(error.message);
    else setSent(true);
  }

  async function verify(e: React.FormEvent) {
    e.preventDefault();
    setError("");
    const { error } = await supabase.auth.verifyOtp({ email, token: code, type: "email" });
    if (error) setError(error.message);
  }

  return (
    <main className="mx-auto max-w-sm p-6">
      <h1 className="mb-4 text-2xl font-bold">Movie Tracker</h1>
      {!sent ? (
        <form onSubmit={sendCode} className="flex flex-col gap-3">
          <input type="email" required placeholder="Email" value={email}
            onChange={(e) => setEmail(e.target.value)}
            className="field" />
          <button disabled={busy} className="field text-white disabled:opacity-50">
            {busy ? "Sending…" : "Send code"}
          </button>
        </form>
      ) : (
        <form onSubmit={verify} className="flex flex-col gap-3">
          <p>Code sent to {email}</p>
          <input inputMode="numeric" required placeholder="Code" value={code}
            onChange={(e) => setCode(e.target.value.trim())}
            className="field" />
          <button disabled={busy} className="field text-white disabled:opacity-50">
            {busy ? "Sending…" : "Send code"}
          </button>
        </form>
      )}
      {error && <p className="mt-3 text-red-600">{error}</p>}
    </main>
  );
}