"use client";

export default function ThemeToggle() {
  function toggle() {
    const next = document.documentElement.dataset.theme === "dark" ? "light" : "dark";
    document.documentElement.dataset.theme = next;
    localStorage.setItem("theme", next);
  }

  return (
    <button onClick={toggle} aria-label="Toggle theme"
      className="fixed right-4 bottom-[calc(1rem+env(safe-area-inset-bottom))] h-11 w-11 rounded-full border bg-surface text-lg shadow">
      {/* no React state: CSS decides which icon shows */}
      <span className="dark:hidden">🌙</span>
      <span className="hidden dark:inline">☀️</span>
    </button>
  );
}