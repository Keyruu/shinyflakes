import { dec } from "./format.ts";

export type Route =
  | { kind: "repos" }
  | { kind: "repo"; repo: string; ref?: string; path: string }
  | { kind: "pulls"; repo: string }
  | { kind: "pull"; repo: string; rkey: string }
  | { kind: "access"; repo: string };

/** `#/r/<did>[/<ref>[/<path…>]]`, `#/p/<did>[/<rkey>]`, `#/a/<did>`, anything else lists repos. */
export function parseRoute(hash: string): Route {
  const parts = hash.replace(/^#\/?/, "").split("/").filter(Boolean);
  if (parts[0] === "p" && parts.length > 2) return { kind: "pull", repo: dec(parts[1]), rkey: dec(parts[2]) };
  if (parts[0] === "p" && parts.length > 1) return { kind: "pulls", repo: dec(parts[1]) };
  if (parts[0] === "a" && parts.length > 1) return { kind: "access", repo: dec(parts[1]) };
  if (parts[0] === "r" && parts.length > 1) {
    return {
      kind: "repo",
      repo: dec(parts[1]),
      ref: parts[2] ? dec(parts[2]) : undefined,
      path: parts.slice(3).map(dec).join("/"),
    };
  }
  return { kind: "repos" };
}
