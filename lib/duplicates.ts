const MAX_YEAR = new Date().getFullYear() + 2;

export function normalize(raw: string) {
  return raw
    .toLowerCase()
    .normalize("NFD").replace(/[\u0300-\u036f]/g, "")
    .replace(/[^\p{L}\p{N}\s]/gu, " ")
    .replace(/\s+/g, " ")
    .trim();
}

export function parseTitle(raw: string) {
  const clean = normalize(raw);

  const m = clean.match(/^(.+?)\s+((?:19|20)\d{2})$/);
  // a trailing number counts as a year only if there's a title before it
  // and it's a realistic year, so "1917" and "Blade Runner 2049" stay whole titles
  if (m && Number(m[2]) <= MAX_YEAR) return { title: m[1], year: Number(m[2]) };
  return { title: clean, year: null as number | null };
}

export function isDuplicate(a: string, b: string) {
  const pa = parseTitle(a), pb = parseTitle(b);
  if (pa.title !== pb.title) return false;
  return pa.year === null || pb.year === null || pa.year === pb.year;
}