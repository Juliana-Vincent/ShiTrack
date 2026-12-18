/** Scrolls to an item row and makes it blink once (see .flash in globals.css). */
export function flashItem(id: string) {
  const el = document.getElementById(`item-${id}`);
  if (!el) return;
  el.scrollIntoView({ behavior: "smooth", block: "center" });
  el.classList.remove("flash");
  void el.offsetWidth; // restart the animation if it's already running
  el.classList.add("flash");
}
