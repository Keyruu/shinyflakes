import { afterEach, describe, expect, it, vi } from "vitest";
import { mockKnot } from "./test/mockKnot.ts";

const PUBLIC = "did:plc:public";

const manifest = (name: string, description: string) => ({
  records: [{ uri: "at://x/org.tangled.repo.manifest/self", value: { declaration: { name, owner: "did:plc:owner" }, description } }],
});

const until = async (check: () => boolean) => {
  const deadline = Date.now() + 15_000;
  while (!check() && Date.now() < deadline) await new Promise((resolve) => setTimeout(resolve, 10));
  if (!check()) throw new Error(`timed out; body: ${document.body.textContent}`);
};

// repo list state is module-level, so each test gets fresh modules
const freshApp = async () => {
  vi.resetModules();
  const svelte = await import("svelte");
  return { App: (await import("./App.svelte")).default, ...svelte };
};

afterEach(() => {
  vi.unstubAllGlobals();
  document.body.innerHTML = "";
  location.hash = "";
});

describe("anonymous browsing", () => {
  it("lists public repos, then opens one with files, README and commits", async () => {
    const { calls } = mockKnot({
      "com.atproto.sync.listRepos": () => ({ repos: [{ did: "did:web:knot.keyruu.de" }, { did: PUBLIC }] }),
      "com.atproto.repo.listRecords": () => manifest("shinyflakes", "❄️ nix fleet"),
      "com.atproto.repo.getRecord": () => ({ value: { pinnedRepositories: [] } }),
      "org.tangled.git.listBranches": () => ({ branches: [{ name: "main" }], defaultBranch: "main" }),
      "org.tangled.git.listTags": () => ({ tags: [] }),
      "org.tangled.git.getTree": () => ({
        entries: [
          { name: "README.md", mode: "0100644", size: 20, lastCommit: { message: "docs: readme\n\nbody" } },
          { name: "modules", mode: "0040000", size: 0 },
        ],
      }),
      "org.tangled.git.getBlob": () => new Response("# Hello fleet\n\n<script>bad()</script>"),
      "org.tangled.git.listCommits": () => ({
        commits: [{ hash: "0123456789abcdef", message: "feat: things", author: { name: "Lucas", when: "2026-01-01T00:00:00Z" } }],
      }),
    });

    const { App, mount, unmount, flushSync } = await freshApp();
    const app = mount(App, { target: document.body });
    await until(() => document.body.textContent!.includes("shinyflakes"));
    expect(document.querySelector("h1")?.textContent).toBe("Repos");
    expect(document.body.textContent).toContain("1 repo");
    expect(document.body.textContent).not.toContain("did:web:knot.keyruu.de");
    // no session in jsdom (not a secure context): no sign-in, no auth headers
    expect(document.body.textContent).not.toContain("Sign in");
    expect(calls.every((c) => c.auth === null)).toBe(true);

    const search = document.querySelector<HTMLInputElement>('input[type="search"]')!;
    search.value = "nomatch";
    search.dispatchEvent(new Event("input"));
    flushSync();
    expect(document.body.textContent).toContain("No loaded repos match your search.");

    location.hash = `#/r/${encodeURIComponent(PUBLIC)}`;
    await until(() => !!document.querySelector(".readme h1"));
    expect(document.querySelector(".repo-banner h1")?.textContent).toBe("shinyflakes");
    expect(document.querySelector(".file-tree")?.textContent).toContain("modules");
    expect(document.querySelector(".readme")?.innerHTML).not.toContain("<script");
    expect(document.querySelector(".commits")?.textContent).toContain("01234567");
    expect(document.body.textContent).not.toContain("Access");
    unmount(app);
  });

  it("shows a retryable error when the knot is down", async () => {
    mockKnot({
      "com.atproto.sync.listRepos": () => new Response(JSON.stringify({ message: "boom" }), { status: 500 }),
      "com.atproto.repo.getRecord": () => ({ value: {} }),
    });
    const { App, mount, unmount, flushSync } = await freshApp();
    const app = mount(App, { target: document.body });
    await until(() => !!document.querySelector('[role="alert"]'));
    expect(document.querySelector('[role="alert"]')?.textContent).toBe("boom");
    expect(document.querySelector(".panel button")?.textContent).toBe("Retry");
    unmount(app);
  });
});
