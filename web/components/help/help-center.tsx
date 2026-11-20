"use client";

import Link from "next/link";
import type { HelpItem as Item, HelpTopic as Topic } from "@/lib/help";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useRef, useState, type RefObject, type KeyboardEvent as ReactKeyboardEvent } from "react";
import { ArrowUpRight, Coins, FileText, Mic, Rocket, Scale, Search, ShieldCheck, X, type LucideIcon } from "lucide-react";

/**
 * The help centre: a search field first, then the topics, then every fix.
 *
 * The full list is rendered on the server with an empty query, so every fix is
 * in the initial HTML for search engines and readers without scripts; typing
 * only narrows what is already there. Filtering is instant and unanimated on
 * purpose, since people type here dozens of times in a row.
 */

const ICONS: Record<Topic["icon"], LucideIcon> = {
  rocket: Rocket,
  audio: Mic,
  coins: Coins,
  shield: ShieldCheck,
  files: FileText,
};

const POPULAR = ["microphone", "credits", "overlay", "shortcuts", "phone", "language"];

function score(item: Item, topic: Topic, tokens: string[]): number {
  const symptom = item.symptom.toLowerCase();
  const cause = item.cause.toLowerCase();
  const rest = [...item.steps, topic.title, ...(item.aliases ?? [])].join(" ").toLowerCase();
  let total = 0;
  for (const token of tokens) {
    const inSymptom = symptom.includes(token);
    const inCause = cause.includes(token);
    const inRest = rest.includes(token);
    if (![inSymptom, inCause, inRest].some(Boolean)) return 0;
    total += (inSymptom ? 3 : 0) + (inCause ? 2 : 0) + (inRest ? 1 : 0);
  }
  return total;
}

function FixRow({ item, label }: { item: Item; label?: string }) {
  return (
    <li>
      <Link
        href={`/help/${item.slug}`}
        data-help-result
        className="group/row flex min-h-16 items-start justify-between gap-4 px-5 py-4 transition-colors duration-150 ease-out focus-visible:bg-white/[0.04] sm:px-6 [@media(hover:hover)]:hover:bg-white/[0.03]"
      >
        <span className="min-w-0">
          <span className="block font-display text-[15.5px] leading-snug font-bold tracking-[-0.01em] text-white">
            {item.symptom}
          </span>
          <span className="mt-1 line-clamp-2 block max-w-[68ch] text-[13.5px] leading-snug text-ink-tertiary">
            {item.cause}
          </span>
        </span>
        <span className="mt-0.5 flex shrink-0 items-center gap-2 text-[12.5px] text-ink-tertiary">
          {label ? <span className="hidden sm:inline">{label}</span> : null}
          <ArrowUpRight
            className="size-4 text-ink-tertiary transition-[color,transform] duration-150 ease-out group-hover/row:translate-x-px group-hover/row:-translate-y-px group-hover/row:text-brand-300"
            aria-hidden="true"
          />
        </span>
      </Link>
    </li>
  );
}

export function HelpCenter({ topics }: { topics: Topic[] }) {
  const { query, setQuery, inputRef, resultsRef, results, searching, onInputKeyDown } = useHelpSearch(topics);
  const total = topics.reduce((sum, topic) => sum + topic.items.length, 0);

  return (
    <>
      <HelpSearchHeader total={total} query={query} setQuery={setQuery} inputRef={inputRef} onInputKeyDown={onInputKeyDown} />

      <div className="mx-auto max-w-content px-4 pb-24 sm:px-6 md:px-10">
        <div ref={resultsRef} aria-live="polite">
          {searching ? (
            <HelpSearchResults results={results} query={query} clearSearch={() => setQuery("")} />
          ) : (
            <HelpTopicBrowser topics={topics} />
          )}
        </div>

        <HelpSupportLinks />
      </div>
    </>
  );
}

type HelpSearchProps = {
  query: string;
  setQuery: (query: string) => void;
  inputRef: RefObject<HTMLInputElement | null>;
  onInputKeyDown: (event: ReactKeyboardEvent<HTMLInputElement>) => void;
};

type HelpResult = { item: Item; topic: Topic; score: number };

function useHelpSearch(topics: Topic[]) {
  const router = useRouter();
  const [query, setQuery] = useState("");
  const inputRef = useRef<HTMLInputElement>(null);
  const resultsRef = useRef<HTMLDivElement>(null);

  const tokens = useMemo(() => query.toLowerCase().split(/\s+/).filter(Boolean), [query]);
  const results = useMemo(() => searchHelp(topics, tokens), [topics, tokens]);

  useSearchShortcuts(inputRef);

  function onInputKeyDown(event: React.KeyboardEvent<HTMLInputElement>) {
    switch (event.key) {
      case "Escape":
        clearOrBlurSearch(query, setQuery, inputRef);
        return;
      case "Enter":
        if (results[0]) router.push(`/help/${results[0].item.slug}`);
        return;
      case "ArrowDown":
        focusFirstResult(event, resultsRef);
    }
  }

  const searching = tokens.length > 0;

  return { query, setQuery, inputRef, resultsRef, results, searching, onInputKeyDown };
}

function searchHelp(topics: Topic[], tokens: string[]): HelpResult[] {
  if (!tokens.length) return [];
  return topics
    .flatMap(topic => topic.items.map(item => ({ item, topic, score: score(item, topic, tokens) })))
    .filter(entry => entry.score > 0)
    .sort((a, b) => b.score - a.score);
}

function useSearchShortcuts(inputRef: RefObject<HTMLInputElement | null>) {
  // ⌘K, Ctrl+K and "/" jump to the search from anywhere on the page.
  useEffect(() => {
    function onKeyDown(event: KeyboardEvent) {
      const target = event.target as HTMLElement | null;
      if (isSearchShortcut(event, target)) {
        event.preventDefault();
        inputRef.current?.focus();
        inputRef.current?.select();
      }
    }
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [inputRef]);
}

function HelpSearchHeader({ total, query, setQuery, inputRef, onInputKeyDown }: HelpSearchProps & { total: number }) {
  return (
    <header className="relative isolate overflow-hidden bg-grain px-4 pt-28 pb-12 sm:px-6 sm:pt-32 sm:pb-16 md:px-10">
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute -top-56 left-1/2 h-[520px] w-[920px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(var(--brand-rgb)/0.14),transparent_66%)]" />
        <div className="absolute inset-0 bg-lattice-brand opacity-30 [mask-image:linear-gradient(to_bottom,black,transparent_85%)]" />
        <div className="absolute inset-x-0 bottom-0 h-40 bg-gradient-to-t from-surface-base to-transparent" />
      </div>

      <div className="mx-auto max-w-3xl text-center">
        <h1 className="font-display text-[clamp(2.4rem,6vw,3.75rem)] leading-[1.05] font-extrabold tracking-[-0.04em] text-white">
          Help center
        </h1>
        <p className="mt-3 text-[15px] text-ink-secondary sm:text-base">
          {total} fixes for setup, transcription, credits, meetings and privacy.
        </p>

        <HelpSearchForm query={query} setQuery={setQuery} inputRef={inputRef} onInputKeyDown={onInputKeyDown} />

        <div className="mt-5 flex flex-wrap items-center justify-center gap-2 text-[13px]">
          <span className="text-ink-tertiary">Popular</span>
          {POPULAR.map((word) => (
            <button
              key={word}
              type="button"
              onClick={() => {
                setQuery(word);
                inputRef.current?.focus();
              }}
              className="inline-flex min-h-9 items-center rounded-full border border-white/10 bg-white/[0.04] px-3.5 font-medium text-ink-secondary transition-[background-color,border-color,color,transform] duration-150 ease-out active:scale-[0.96] [@media(hover:hover)]:hover:border-white/20 [@media(hover:hover)]:hover:bg-white/[0.08] [@media(hover:hover)]:hover:text-white"
            >
              {word}
            </button>
          ))}
        </div>
      </div>
    </header>
  );
}

function HelpSearchForm({ query, setQuery, inputRef, onInputKeyDown }: HelpSearchProps) {
  return (
    <form
      role="search"
      onSubmit={(event) => event.preventDefault()}
      className="group/search relative mt-8 text-left"
    >
      <label htmlFor="help-search" className="sr-only">
        Search the help center
      </label>
      <Search
        className="pointer-events-none absolute top-1/2 left-5 size-5 -translate-y-1/2 text-ink-tertiary transition-colors duration-150 group-focus-within/search:text-brand-300"
        aria-hidden="true"
      />
      <input
        ref={inputRef}
        id="help-search"
        type="search"
        inputMode="search"
        autoComplete="off"
        spellCheck={false}
        value={query}
        onChange={(event) => setQuery(event.target.value)}
        onKeyDown={onInputKeyDown}
        placeholder="Search for a fix"
        className="h-14 w-full rounded-2xl border border-white/[0.12] bg-[#0b0b0f]/90 pr-24 pl-14 text-[16px] text-white shadow-[0_20px_60px_-24px_rgba(255,85,0,0.35),inset_0_1px_0_rgba(255,255,255,0.06)] backdrop-blur-xl outline-none transition-[border-color,box-shadow] duration-150 ease-out placeholder:text-ink-tertiary focus:border-brand-400/60 focus:shadow-[0_0_0_4px_rgba(255,85,0,0.14),0_20px_60px_-24px_rgba(255,85,0,0.45),inset_0_1px_0_rgba(255,255,255,0.06)] [&::-webkit-search-cancel-button]:hidden sm:h-16 sm:text-[17px]"
      />
      <div className="absolute top-1/2 right-3 flex -translate-y-1/2 items-center gap-2">
        {query ? (
          <button
            type="button"
            onClick={() => {
              setQuery("");
              inputRef.current?.focus();
            }}
            aria-label="Clear search"
            className="inline-flex size-9 items-center justify-center rounded-full text-ink-secondary transition-[background-color,color,transform] duration-150 ease-out active:scale-[0.94] [@media(hover:hover)]:hover:bg-white/[0.08] [@media(hover:hover)]:hover:text-white"
          >
            <X className="size-4" aria-hidden="true" />
          </button>
        ) : (
          <kbd
            aria-hidden="true"
            className="hidden items-center gap-1 rounded-lg border border-white/[0.12] bg-white/[0.05] px-2 py-1 font-mono text-[12px] text-ink-secondary sm:inline-flex"
          >
            ⌘ K
          </kbd>
        )}
      </div>
    </form>
  );
}

function HelpSearchResults({ results, query, clearSearch }: { results: HelpResult[]; query: string; clearSearch: () => void }) {
  return (
    <section aria-label="Search results" className="mx-auto max-w-3xl">
      <p className="mb-4 text-[14px] text-ink-secondary">
        {results.length
          ? `${results.length} ${results.length === 1 ? "fix" : "fixes"} for “${query.trim()}”`
          : `No fix matches “${query.trim()}”`}
      </p>
      {results.length ? (
        <ul className="divide-y divide-white/[0.06] overflow-hidden rounded-[22px] border border-white/[0.08] bg-[#07070a] shadow-card">
          {results.map(({ item, topic }) => (
            <FixRow key={item.slug} item={item} label={topic.title} />
          ))}
        </ul>
      ) : (
        <div className="rounded-[22px] border border-white/[0.08] bg-[#07070a] px-6 py-10 text-center shadow-card">
          <p className="font-display text-[17px] font-bold text-white">Nothing here yet</p>
          <p className="mx-auto mt-2 max-w-md text-[14px] leading-relaxed text-ink-secondary">
            Try a shorter word, such as “mic” or “credit”. If it is a new problem, write to us and a person
            will reply.
          </p>
          <div className="mt-5 flex flex-wrap justify-center gap-3">
            <button
              type="button"
              onClick={clearSearch}
              className="inline-flex min-h-11 items-center rounded-full border border-white/10 bg-white/[0.05] px-5 text-[14px] font-semibold text-white transition-[background-color,transform] duration-150 ease-out active:scale-[0.97] [@media(hover:hover)]:hover:bg-white/[0.09]"
            >
              Clear search
            </button>
            <Link
              href="/contact"
              className="inline-flex min-h-11 items-center rounded-full bg-brand-400 px-5 text-[14px] font-semibold text-white transition-[background-color,transform] duration-150 ease-out active:scale-[0.97] [@media(hover:hover)]:hover:bg-brand-hover"
            >
              Contact support
            </Link>
          </div>
        </div>
      )}
    </section>
  );
}

function HelpTopicBrowser({ topics }: { topics: Topic[] }) {
  return (
    <>
      <HelpTopicNav topics={topics} />

      <div className="mt-14 space-y-12">
        {topics.map((topic) => (
          <section key={topic.id} id={topic.id} aria-labelledby={`${topic.id}-title`} className="scroll-mt-28">
            <div className="mb-4 flex items-baseline justify-between gap-4">
              <h2
                id={`${topic.id}-title`}
                className="font-display text-[clamp(1.4rem,3vw,1.85rem)] font-extrabold tracking-[-0.03em] text-white"
              >
                {topic.title}
              </h2>
              <span className="text-[13px] text-ink-tertiary">{topic.eyebrow}</span>
            </div>
            <ul className="divide-y divide-white/[0.06] overflow-hidden rounded-[22px] border border-white/[0.08] bg-[#07070a] shadow-card">
              {topic.items.map((item) => (
                <FixRow key={item.slug} item={item} />
              ))}
            </ul>
          </section>
        ))}
      </div>
    </>
  );
}

function HelpTopicNav({ topics }: { topics: Topic[] }) {
  return (
    <nav aria-label="Help topics">
      <ul className="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
        {topics.map((topic) => {
          const Icon = ICONS[topic.icon];
          return (
            <li key={topic.id}>
              <a
                href={`#${topic.id}`}
                className="group flex h-full flex-col rounded-[20px] border border-white/[0.08] bg-gradient-to-b from-[#0b0b0f] to-[#060608] p-5 shadow-card transition-[border-color,transform] duration-150 ease-out active:scale-[0.985] [@media(hover:hover)]:hover:border-white/[0.18]"
              >
                <span className="flex size-10 items-center justify-center rounded-xl border border-brand-400/25 bg-brand-400/10 text-brand-300">
                  <Icon className="size-[18px]" aria-hidden="true" />
                </span>
                <span className="mt-4 font-display text-[16.5px] font-bold tracking-[-0.015em] text-white">
                  {topic.title}
                </span>
                <span className="mt-1 text-[13.5px] leading-snug text-ink-secondary">{topic.blurb}</span>
                <span className="mt-4 text-[12.5px] text-ink-tertiary">
                  {topic.items.length} {topic.items.length === 1 ? "fix" : "fixes"}
                </span>
              </a>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}

function HelpSupportLinks() {
  return (
    <aside className="mt-16 grid gap-4 md:grid-cols-2">
      <div className="flex flex-col items-start gap-3 rounded-[22px] border border-white/[0.08] bg-gradient-to-b from-[#0b0b0f] to-[#060608] p-6 shadow-card sm:p-7">
        <span className="flex size-10 items-center justify-center rounded-xl border border-white/10 bg-white/[0.04] text-ink-secondary">
          <Scale className="size-[18px]" aria-hidden="true" />
        </span>
        <h2 className="font-display text-[18px] font-bold tracking-[-0.015em] text-white">Comparing assistants?</h2>
        <p className="max-w-[44ch] text-[14.5px] leading-relaxed text-ink-secondary">
          See Meeting Flow next to Cluely, Final Round AI, Interview Coder, Interview Copilot and Parakeet AI.
        </p>
        <Link
          href="/compare"
          className="mt-1 inline-flex min-h-11 items-center gap-1.5 text-[14px] font-semibold text-brand-300 transition-colors duration-150 hover:text-brand-200"
        >
          See the comparisons
          <ArrowUpRight className="size-4" aria-hidden="true" />
        </Link>
      </div>
      <div className="flex flex-col items-start gap-3 rounded-[22px] border border-brand-400/25 bg-gradient-to-b from-brand-500/[0.08] to-[#060608] p-6 shadow-card sm:p-7">
        <h2 className="font-display text-[18px] font-bold tracking-[-0.015em] text-white">Still stuck?</h2>
        <p className="max-w-[44ch] text-[14.5px] leading-relaxed text-ink-secondary">
          Send your operating system, the app version from Settings → About & Support, and what you were doing. A person
          reads every message.
        </p>
        <Link
          href="/contact"
          className="mt-1 inline-flex min-h-11 items-center rounded-full border border-white/10 bg-gradient-to-b from-white/[0.1] to-white/[0.03] px-5 text-[14px] font-semibold text-white shadow-btn-3d-dark transition-[transform,border-color] duration-150 ease-out active:scale-[0.97] [@media(hover:hover)]:hover:-translate-y-0.5 [@media(hover:hover)]:hover:border-white/20"
        >
          Contact support
        </Link>
      </div>
    </aside>
  );
}

function isSearchShortcut(event: KeyboardEvent, target: HTMLElement | null) {
  if (event.key.toLowerCase() === "k") return event.metaKey || event.ctrlKey;
  if (event.key !== "/") return false;
  if (target?.isContentEditable) return false;
  return !["INPUT", "TEXTAREA"].includes(target?.tagName ?? "");
}

function focusFirstResult(event: ReactKeyboardEvent<HTMLInputElement>, resultsRef: RefObject<HTMLDivElement | null>) {
  const first = resultsRef.current?.querySelector<HTMLAnchorElement>("[data-help-result]");
  if (!first) return;
  event.preventDefault();
  first.focus();
}

function clearOrBlurSearch(query: string, setQuery: (query: string) => void, inputRef: RefObject<HTMLInputElement | null>) {
  if (query) {
    setQuery("");
    return;
  }
  inputRef.current?.blur();
}
