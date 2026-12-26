import { describe, expect, it } from "vitest";
import { clientMetadata } from "./oauthMetadata.ts";
import { KNOT_METHODS, scopeCovers } from "./scopes.ts";

describe("client metadata", () => {
  it("is a public browser client on the knot origin", () => {
    expect(clientMetadata.client_id).toBe("https://knot.keyruu.de/oauth-client-metadata.json");
    expect(clientMetadata.redirect_uris).toEqual(["https://knot.keyruu.de/"]);
    expect(clientMetadata.token_endpoint_auth_method).toBe("none");
    expect(clientMetadata.dpop_bound_access_tokens).toBe(true);
  });

  it("grants every knot method the UI mints for, and nothing broad", () => {
    for (const lxm of KNOT_METHODS) expect(scopeCovers(clientMetadata.scope, lxm)).toBe(true);
    expect(clientMetadata.scope.split(" ")[0]).toBe("atproto");
    expect(clientMetadata.scope).not.toContain("transition:generic");
    expect(clientMetadata.scope).not.toMatch(/repo:|blob:|rpc:\*/);
  });
});

describe("scopeCovers", () => {
  it("matches single and grouped rpc grants at aud=*", () => {
    expect(scopeCovers("atproto rpc:a.b.c?aud=*", "a.b.c")).toBe(true);
    expect(scopeCovers("atproto rpc?lxm=a.b.c&lxm=d.e.f&aud=*", "d.e.f")).toBe(true);
    expect(scopeCovers("atproto rpc:a.b.c?aud=did:web:x%23y", "a.b.c")).toBe(false);
    expect(scopeCovers("atproto", "a.b.c")).toBe(false);
    expect(scopeCovers("atproto transition:generic", "a.b.c")).toBe(true);
  });
});

describe("scope coverage", () => {
  // every knot git method the source calls must be in KNOT_READS, or signed-in
  // reads of private repos fail with MissingGrant at runtime
  const sources = import.meta.glob(["../**/*.ts", "../**/*.svelte", "!../**/*.test.ts"], {
    query: "?raw",
    import: "default",
    eager: true,
  }) as Record<string, string>;

  it("requests every org.tangled.git method the UI calls", () => {
    const called = new Set(
      Object.values(sources).flatMap((text) => [...text.matchAll(/"(org\.tangled\.git\.[A-Za-z]+)"/g)].map((m) => m[1])),
    );
    expect(called.size).toBeGreaterThan(0);
    for (const lxm of called) expect(KNOT_METHODS, `${lxm} is called but not requested`).toContain(lxm);
  });
});
