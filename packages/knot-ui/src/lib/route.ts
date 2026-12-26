import { dec } from "./format.ts";

/** A 1-based, inclusive line range in a file. */
export interface LineRange {
  start: number;
  end: number;
}

export type Route =
  | { kind: "repos" }
  | { kind: "repo"; repo: string; ref?: string; path: string; lines?: LineRange }
  | { kind: "pulls"; repo: string }
  | { kind: "pull"; repo: string; rkey: string }
  | { kind: "access"; repo: string }
  | { kind: "commit"; repo: string; rev: string };

// `?L10` or `?L10-L20` after a file route, as on GitHub; `?` never appears raw
// in a route because every segment is percent-encoded
const LINES = /\?L(\d+)(?:-L?(\d+))?$/;

/** Splits the line-range suffix off a hash. */
export function splitLines(hash: string): { base: string; lines?: LineRange } {
  const match = LINES.exec(hash);
  if (!match) return { base: hash.replace(/\?.*$/, "") };
  const a = Number(match[1]);
  const b = match[2] ? Number(match[2]) : a;
  const base = hash.slice(0, match.index);
  if (a < 1 || b < 1) return { base };
  return { base, lines: { start: Math.min(a, b), end: Math.max(a, b) } };
}

// `?h=<slug>` after a markdown route scrolls to that heading: the URL's own
// fragment is taken by the router
const HEADING = /\?h=([^?]+)$/;

/** The heading a markdown route points at, if any. */
export function headingOf(hash: string): string | null {
  const match = HEADING.exec(hash);
  return match ? decodeURIComponent(match[1]) : null;
}

/** `?h=<slug>`; empty without a heading. */
export const headingSuffix = (slug: string | null): string => (slug ? `?h=${encodeURIComponent(slug)}` : "");

/** `?L10` or `?L10-L20`; empty without a range. */
export const lineSuffix = (lines?: LineRange | null): string =>
  !lines ? "" : lines.start === lines.end ? `?L${lines.start}` : `?L${lines.start}-L${lines.end}`;

/** `#/r/<did>[/<ref>[/<path…>]][?L<a>[-L<b>]]`, `#/c/<did>/<rev>`, `#/p/<did>[/<rkey>]`, `#/a/<did>`, anything else lists repos. */
export function parseRoute(hash: string): Route {
  const { base, lines } = splitLines(hash);
  const parts = base.replace(/^#\/?/, "").split("/").filter(Boolean);
  if (parts[0] === "p" && parts.length > 2) return { kind: "pull", repo: dec(parts[1]), rkey: dec(parts[2]) };
  if (parts[0] === "p" && parts.length > 1) return { kind: "pulls", repo: dec(parts[1]) };
  if (parts[0] === "a" && parts.length > 1) return { kind: "access", repo: dec(parts[1]) };
  if (parts[0] === "c" && parts.length > 2) return { kind: "commit", repo: dec(parts[1]), rev: dec(parts[2]) };
  if (parts[0] === "r" && parts.length > 1) {
    return {
      kind: "repo",
      repo: dec(parts[1]),
      ref: parts[2] ? dec(parts[2]) : undefined,
      path: parts.slice(3).map(dec).join("/"),
      ...(lines ? { lines } : {}),
    };
  }
  return { kind: "repos" };
}
