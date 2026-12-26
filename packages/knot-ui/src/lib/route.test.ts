import { describe, expect, it } from "vitest";
import { headingOf, headingSuffix, lineSuffix, parseRoute, splitLines } from "./route.ts";

describe("parseRoute", () => {
  it("reads every route", () => {
    expect(parseRoute("")).toEqual({ kind: "repos" });
    expect(parseRoute("#/")).toEqual({ kind: "repos" });
    expect(parseRoute("#/r/did%3Aplc%3Aabc")).toEqual({ kind: "repo", repo: "did:plc:abc", ref: undefined, path: "" });
    expect(parseRoute("#/r/did%3Aplc%3Aabc/feat%2Fx/src/a%20b.ts")).toEqual({
      kind: "repo",
      repo: "did:plc:abc",
      ref: "feat/x",
      path: "src/a b.ts",
    });
    expect(parseRoute("#/p/did%3Aplc%3Aabc")).toEqual({ kind: "pulls", repo: "did:plc:abc" });
    expect(parseRoute("#/p/did%3Aplc%3Aabc/3kx")).toEqual({ kind: "pull", repo: "did:plc:abc", rkey: "3kx" });
    expect(parseRoute("#/a/did%3Aplc%3Aabc")).toEqual({ kind: "access", repo: "did:plc:abc" });
    expect(parseRoute("#/c/did%3Aplc%3Aabc/1f3df93")).toEqual({ kind: "commit", repo: "did:plc:abc", rev: "1f3df93" });
  });
});

describe("line ranges", () => {
  it("parses single lines and ranges, in either order", () => {
    expect(parseRoute("#/r/did%3Aplc%3Aabc/main/a.nix?L7")).toMatchObject({ path: "a.nix", lines: { start: 7, end: 7 } });
    expect(parseRoute("#/r/did%3Aplc%3Aabc/main/a.nix?L20-L10")).toMatchObject({ lines: { start: 10, end: 20 } });
    expect(parseRoute("#/r/did%3Aplc%3Aabc/main/a.nix?L3-5")).toMatchObject({ lines: { start: 3, end: 5 } });
  });

  it("ignores junk and keeps the path intact", () => {
    expect(parseRoute("#/r/did%3Aplc%3Aabc/main/a.nix?L0")).toEqual({
      kind: "repo",
      repo: "did:plc:abc",
      ref: "main",
      path: "a.nix",
    });
    expect(parseRoute("#/r/did%3Aplc%3Aabc/main/a%3F.nix")).toMatchObject({ path: "a?.nix" });
  });

  it("round-trips through lineSuffix", () => {
    expect(lineSuffix({ start: 4, end: 4 })).toBe("?L4");
    expect(lineSuffix({ start: 4, end: 9 })).toBe("?L4-L9");
    expect(lineSuffix(null)).toBe("");
    expect(splitLines("#/r/x/main/a.nix" + lineSuffix({ start: 2, end: 3 }))).toEqual({
      base: "#/r/x/main/a.nix",
      lines: { start: 2, end: 3 },
    });
  });
});

describe("heading links", () => {
  it("round-trips a heading and keeps it out of the route", () => {
    const hash = `#/r/did%3Aplc%3Aabc/main/docs/a.md${headingSuffix("join-the-tailnet")}`;
    expect(headingOf(hash)).toBe("join-the-tailnet");
    expect(parseRoute(hash)).toEqual({ kind: "repo", repo: "did:plc:abc", ref: "main", path: "docs/a.md" });
    expect(headingOf("#/r/did%3Aplc%3Aabc/main/a.md?L3")).toBeNull();
    expect(headingSuffix(null)).toBe("");
  });
});
