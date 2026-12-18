"use client";
import Link from "next/link";
import { useParams, useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { useGroup } from "@/lib/useGroup";
import { COLORS } from "@/helpers/colors";
import ItemRow from "@/components/ItemRow";
import SortMenu from "@/components/SortMenu";
import HashtagInput from "@/components/HashtagInput";
import TagBar from "@/components/TagBar";
import SearchResults from "@/components/SearchResults";
import GroupDialogs from "@/components/GroupDialogs";
import NotFound from "@/components/NotFound";
import { flashItem } from "@/lib/flash";
import type { Item } from "@/lib/types";

/** /g/<groupId>/s/<sectionId> — one section's items */
export default function SectionPage() {
  const { groupId, sectionId } = useParams<{ groupId: string; sectionId: string }>();
  const router = useRouter();
  const g = useGroup(groupId);
  const [query, setQuery] = useState("");
  const [draft, setDraft] = useState("");
  const [showColors, setShowColors] = useState(false);

  // arrived from a search with ?item=<id> → once the list is on screen, jump to that item
  const ready = g.status === "ready";
  useEffect(() => {
    if (!ready) return;
    const id = new URLSearchParams(window.location.search).get("item");
    if (!id) return;
    requestAnimationFrame(() => flashItem(id));
    window.history.replaceState(null, "", window.location.pathname); // a reload won't jump again
  }, [ready]);

  if (g.status === "loading") return null;
  const section = g.sections.find((s) => s.id === sectionId);
  if (g.status === "missing" || !section) return <NotFound />;

  const list = g.itemsIn(section.id);

  function goTo(item: Item) {
    if (item.section_id === section?.id) {
      setQuery("");                              // close the search, show the full list…
      setTimeout(() => flashItem(item.id), 0);   // …then jump once it's rendered
    } else {
      router.push(`/g/${groupId}/s/${item.section_id}?item=${item.id}`);
    }
  }

  async function deleteSection() {
    // replace (not push) so Back doesn't lead to the deleted section
    if (section && (await g.removeSection(section))) router.replace(`/g/${groupId}`);
  }

  return (
    // the whole page is tinted with the section's colour
    <div className="section-card min-h-screen" style={{ "--section": section.color } as React.CSSProperties}>
      <main className="mx-auto max-w-xl px-4 pb-28">
        <header className="section-card sticky top-0 z-20 -mx-4 mb-4 px-4 pt-4 pb-3">
          <div className="mb-3 flex items-center gap-1">
            <Link href={`/g/${groupId}`} className="icon-btn" aria-label={`Back to ${g.group?.name}`}>←</Link>
            <button onClick={() => setShowColors(!showColors)} className="icon-btn opacity-100" aria-label="Change colour">
              <span className="h-5 w-5 rounded-full border" style={{ backgroundColor: section.color }} />
            </button>
            <h1 className="flex-1 truncate text-2xl font-bold">{section.name}</h1>
            <button onClick={() => g.renameSection(section)} className="icon-btn" aria-label="Rename section">✏️</button>
            <button onClick={deleteSection} className="icon-btn" aria-label="Delete section">🗑️</button>
          </div>

          {showColors && (
            <div className="mb-3 flex flex-wrap gap-2">
              {COLORS.map((c) => (
                <button key={c} aria-label={`Colour ${c}`}
                  onClick={() => { g.updateSection(section, { color: c }); setShowColors(false); }}
                  className={`h-8 w-8 rounded-full border ${c === section.color ? "ring-2 ring-fg ring-offset-2 ring-offset-bg" : ""}`}
                  style={{ backgroundColor: c }} />
              ))}
            </div>
          )}

          <div className="flex gap-2">
            <HashtagInput type="search" placeholder="Search… (# for tags)" value={query}
              onChange={setQuery} tags={g.tags} autoCapitalize="none" className="field" />
            <SortMenu value={section.sort} onChange={(sort) => g.updateSection(section, { sort })} />
          </div>
          <TagBar g={g} query={query} setQuery={setQuery} />
        </header>

        {query.trim() ? (
          <SearchResults g={g} query={query} currentSectionId={section.id} onGoTo={goTo} />
        ) : (
          <>
            <form className="mb-3 flex gap-2"
              onSubmit={async (e) => {
                e.preventDefault();
                if (await g.addItem(section.id, draft)) setDraft(""); // keep the text if it wasn't added
              }}>
              <HashtagInput placeholder="Add… e.g. Drive 2011 #thriller" value={draft}
                onChange={setDraft} tags={g.tags} className="field" />
              <button className="btn btn-primary" aria-label="Add item">+</button>
            </form>

            <p className="mb-1 px-2 text-sm text-muted">{list.length} {list.length === 1 ? "item" : "items"}</p>
            <ul className="flex flex-col">
              {list.map((item) => <ItemRow key={item.id} g={g} item={item} />)}
            </ul>
          </>
        )}

        <GroupDialogs g={g} />
      </main>
    </div>
  );
}
