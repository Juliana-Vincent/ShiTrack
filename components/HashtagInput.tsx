"use client";
import { useState } from "react";
import TagChip from "@/components/TagChip";
import { normalize } from "@/lib/duplicates";
import { splitTags } from "@/lib/tags";
import type { Tag } from "@/lib/types";

type Props = Omit<React.InputHTMLAttributes<HTMLInputElement>, "value" | "onChange"> & {
  value: string;
  onChange: (value: string) => void;
  tags: Tag[];
};

/**
 * A normal input, plus: while you type "#something", existing tags that look
 * similar pop up underneath. Tapping one completes the word.
 */
export default function HashtagInput({ value, onChange, tags, className, ...rest }: Props) {
  const [focused, setFocused] = useState(false);

  // the "#word" being typed at the end of the text (null = not typing a tag)
  const typing = value.match(/(?:^|\s)#([^\s#]*)$/);
  const partial = typing ? normalize(typing[1]) : null;
  const alreadyUsed = splitTags(value.slice(0, typing?.index ?? value.length)).tags;

  const suggestions = focused && partial !== null
    ? tags
        .filter((t) => !alreadyUsed.includes(t.name))
        .filter((t) => normalize(t.name).includes(partial) && t.name !== partial)
        .slice(0, 8)
    : [];

  function pick(tag: Tag) {
    onChange(value.replace(/#[^\s#]*$/, `#${tag.name} `));
  }

  return (
    <div className="relative w-full">
      <input {...rest} value={value} autoComplete="off"
        onChange={(e) => onChange(e.target.value)}
        onFocus={() => setFocused(true)}
        // small delay so tapping a suggestion still works before the list disappears
        onBlur={() => setTimeout(() => setFocused(false), 150)}
        className={className} />

      {suggestions.length > 0 && (
        <ul className="absolute left-0 z-40 mt-2 flex max-w-full flex-wrap gap-2 rounded-xl border bg-surface p-2 shadow-xl">
          {suggestions.map((t) => (
            <li key={t.id}>
              <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => pick(t)}>
                <TagChip tag={t} />
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
