import { describe, expect, it } from "vitest";
import { renderMarkdown } from "./markdown.ts";

describe("renderMarkdown", () => {
  it("renders gfm and strips script", () => {
    const html = renderMarkdown('# Hi\n\n<img src=x onerror="alert(1)"><script>alert(1)</script>\n\n[a](javascript:alert(1)) [b](https://x.test)');
    expect(html).toContain("<h1>Hi</h1>");
    expect(html).not.toMatch(/onerror|<script|javascript:/);
    expect(html).toContain('href="https://x.test"');
    expect(html).toContain('rel="noopener noreferrer"');
  });
});
