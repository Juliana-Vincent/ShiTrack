"use client";
import Link from "next/link";
import { useParams, useRouter } from "next/navigation";
import { useState } from "react";
import { useGroup } from "@/lib/useGroup";
import SectionGrid from "@/components/SectionGrid";
import SearchResults from "@/components/SearchResults";
import GroupDialogs from "@/components/GroupDialogs";
import NotFound from "@/components/NotFound";
import HashtagInput from "@/components/HashtagInput";
import TagBar from "@/components/TagBar";

/** /g/<groupId> — grid of section cards + search across the whole group */
export default function GroupPage() {
  const { groupId } = useParams<{ groupId: string }>();
  const router = useRouter();
  const g = useGroup(groupId);
  const [query, setQuery] = useState("");
  const [newSection, setNewSection] = useState("");

  if (g.status === "loading") return null;
  if (g.status === "missing") return <NotFound />;

  return (
    <main className="mx-auto max-w-xl px-4 pb-28">
      <header className="sticky top-0 z-20 -mx-4 mb-4 bg-bg/90 px-4 pt-4 pb-3 backdrop-blur">
        <div className="mb-3 flex items-center gap-2">
          <Link href="/" className="icon-btn" aria-label="Back to groups">←</Link>
          <h1 className="flex-1 truncate text-2xl font-bold">{g.group?.name}</h1>
        </div>
        <HashtagInput type="search" placeholder="Search… (# for tags)" value={query}
          onChange={setQuery} tags={g.tags} autoCapitalize="none" className="field" />
        <TagBar g={g} query={query} setQuery={setQuery} />
      </header>

      {query.trim() ? (
        <SearchResults g={g} query={query}
          onGoTo={(item) => router.push(`/g/${groupId}/s/${item.section_id}?item=${item.id}`)} />
      ) : (
        <>
          <SectionGrid g={g} />

          <form onSubmit={(e) => { e.preventDefault(); g.addSection(newSection); setNewSection(""); }}
            className="mt-4 flex gap-2">
            <input placeholder="New section, e.g. Unwatched" value={newSection}
              onChange={(e) => setNewSection(e.target.value)} className="field" />
            <button className="btn btn-primary">Add</button>
          </form>

          {g.sections.length > 1 && (
            <p className="mt-3 text-center text-sm text-muted">Hold and drag a section to move it.</p>
          )}
        </>
      )}

      <GroupDialogs g={g} />
    </main>
  );
}
