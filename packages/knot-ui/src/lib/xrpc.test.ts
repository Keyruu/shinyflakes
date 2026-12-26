import { afterEach, describe, expect, it, vi } from "vitest";
import { mockKnot, notFound } from "../test/mockKnot.ts";
import { call, isPrivate, listSpaces, procedure, setViewer } from "./xrpc.ts";

const REPO = "did:plc:secret";

afterEach(() => {
  setViewer(null);
  vi.unstubAllGlobals();
});

describe("knot reads", () => {
  it("stays anonymous without a viewer", async () => {
    const { calls } = mockKnot({ "org.tangled.git.listBranches": () => ({ branches: [] }) });
    await call("org.tangled.git.listBranches", { repo: REPO, limit: 100 }, REPO);
    expect(calls).toHaveLength(1);
    expect(calls[0].auth).toBeNull();
    expect(calls[0].params.get("limit")).toBe("100");
  });

  it("retries a hidden repo with service auth for the repo and method, then reuses the token", async () => {
    const mint = vi.fn(async (aud: string, lxm: string) => `jwt:${aud}:${lxm}`);
    setViewer({ did: "did:plc:me", mint });
    const { calls } = mockKnot({
      "org.tangled.git.getTree": (req) => (req.auth ? { entries: [] } : notFound()),
    });
    await call("org.tangled.git.getTree", { repo: REPO }, REPO);
    expect(calls.map((c) => c.auth)).toEqual([null, `Bearer jwt:${REPO}:org.tangled.git.getTree`]);
    expect(calls[1].init?.cache).toBe("no-store");
    expect(isPrivate(REPO)).toBe(true);

    await call("org.tangled.git.getTree", { repo: REPO, path: "src" }, REPO);
    // known private: straight to auth, cached token
    expect(calls[2].auth).toBe(`Bearer jwt:${REPO}:org.tangled.git.getTree`);
    expect(mint).toHaveBeenCalledTimes(1);
  });

  it("surfaces RepoNotFound when the viewer can't read it either", async () => {
    setViewer({ did: "did:plc:me", mint: async () => "jwt" });
    mockKnot({ "org.tangled.git.getTree": () => notFound() });
    await expect(call("org.tangled.git.getTree", { repo: REPO }, REPO)).rejects.toThrow(/not found/);
  });
});

describe("listSpaces", () => {
  it("pages with a knot-addressed token and marks repos private", async () => {
    const mint = vi.fn(async (aud: string, lxm: string) => `jwt:${aud}:${lxm}`);
    setViewer({ did: "did:plc:me", mint });
    const { calls } = mockKnot({
      "org.tangled.space.listSpaces": (req) =>
        req.params.get("cursor") ? { spaces: [{ uri: "did:plc:b" }] } : { spaces: [{ uri: "did:plc:a" }], cursor: "1" },
    });
    expect(await listSpaces()).toEqual(["did:plc:a", "did:plc:b"]);
    expect(calls[0].auth).toBe("Bearer jwt:did:web:knot.keyruu.de:org.tangled.space.listSpaces");
    expect(isPrivate("did:plc:b")).toBe(true);
  });
});

describe("procedure", () => {
  it("posts with a fresh repo-addressed token and tolerates an empty body", async () => {
    const mint = vi.fn(async (aud: string, lxm: string) => `jwt:${aud}:${lxm}`);
    setViewer({ did: "did:plc:me", mint });
    const { calls } = mockKnot({ "com.atproto.repo.deleteRecord": () => new Response("", { status: 200 }) });
    await procedure("com.atproto.repo.deleteRecord", REPO, { collection: "c", rkey: "k" });
    await procedure("com.atproto.repo.deleteRecord", REPO, { collection: "c", rkey: "k" });
    expect(mint).toHaveBeenCalledTimes(2);
    expect(calls[0].init?.method).toBe("POST");
    expect(JSON.parse(String(calls[0].init?.body))).toEqual({ repo: REPO, collection: "c", rkey: "k" });
  });
});
