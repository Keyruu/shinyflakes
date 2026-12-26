import { describe, expect, it } from "vitest";
import { renderMarkdown, resolveRepoPath } from "./markdown.ts";

describe("renderMarkdown", () => {
  it("renders gfm and strips script", () => {
    const html = renderMarkdown('# Hi\n\n<img src=x onerror="alert(1)"><script>alert(1)</script>\n\n[a](javascript:alert(1)) [b](https://x.test)');
    expect(html).toContain('<h1 id="user-content-hi">Hi</h1>');
    expect(html).not.toMatch(/onerror|<script|javascript:/);
    expect(html).toContain('href="https://x.test"');
    expect(html).toContain('rel="noopener noreferrer"');
  });
});

describe("repo-relative URLs", () => {
  const base = { repo: "did:plc:abc", ref: "main", dir: "docs" };

  it("resolves paths against the file's folder and the repo root", () => {
    expect(resolveRepoPath("docs", "img/a.png")).toBe("docs/img/a.png");
    expect(resolveRepoPath("docs", "./img/../b c.png")).toBe("docs/b c.png");
    expect(resolveRepoPath("docs", "../assets/x.svg")).toBe("assets/x.svg");
    expect(resolveRepoPath("docs", "/assets/x.svg")).toBe("assets/x.svg");
    expect(resolveRepoPath("", "extra/screenshot.png?raw=1#top")).toBe("extra/screenshot.png");
  });

  it("marks relative images for loading and keeps outside images", () => {
    const html = renderMarkdown('![a](img/a.png) <img src="../logo.svg"> ![b](https://example.com/b.png)', base);
    expect(html).toContain('data-repo-path="docs/img/a.png"');
    expect(html).toContain('data-repo-path="logo.svg"');
    expect(html).not.toMatch(/src="img\/a\.png"|src="\.\.\/logo\.svg"/);
    expect(html).toContain('src="https://example.com/b.png"');
    expect(html).toContain('referrerpolicy="no-referrer"');
  });

  it("turns relative links into in-app routes and leaves outside links in new tabs", () => {
    const html = renderMarkdown("[guide](guide.md) [site](https://example.com)", base);
    expect(html).toContain('href="#/r/did%3Aplc%3Aabc/main/docs/guide.md"');
    expect(html).not.toMatch(/guide\.md"[^>]*target/);
    expect(html).toMatch(/href="https:\/\/example\.com"[^>]*target="_blank"/);
  });

  it("gives headings GitHub-style ids and turns fragment links into anchors", () => {
    const html = renderMarkdown("[go](#build-and-deploy)\n\n## Build and deploy\n\n## Nix-on-Droid!\n\n## Build and deploy", base);
    expect(html).toContain('id="user-content-build-and-deploy"');
    expect(html).toContain('id="user-content-build-and-deploy-1"');
    expect(html).toContain('id="user-content-nix-on-droid"');
    expect(html).toContain('data-anchor="build-and-deploy"');
    expect(html).toContain('href="#/r/did%3Aplc%3Aabc/main/docs"');
  });

  it("carries a link's fragment to the other file as ?h=", () => {
    const html = renderMarkdown("[x](../install.md#Join%20the%20Tailnet)", base);
    expect(html).toContain('href="#/r/did%3Aplc%3Aabc/main/install.md?h=join-the-tailnet"');
  });

  it("leaves URLs alone without a base, as in untrusted pull bodies before a head exists", () => {
    expect(renderMarkdown("![a](img/a.png)")).not.toContain("data-repo-path");
  });
});
