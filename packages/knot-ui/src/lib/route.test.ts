import { describe, expect, it } from "vitest";
import { parseRoute } from "./route.ts";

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
  });
});
