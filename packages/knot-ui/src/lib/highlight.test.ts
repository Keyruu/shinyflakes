import { describe, expect, it } from "vitest";
import { highlight, languageFor } from "./highlight.ts";

describe("languageFor", () => {
  it("maps names and extensions", () => {
    expect(languageFor("modules/den.nix")).toBe("nix");
    expect(languageFor("flake.lock")).toBe("json");
    expect(languageFor("Dockerfile")).toBe("dockerfile");
    expect(languageFor("src/App.svelte")).toBe("html");
    expect(languageFor("LICENSE")).toBeNull();
  });
});

describe("highlight", () => {
  it("colours tokens through the css variables theme and escapes source", async () => {
    const html = await highlight('let x = "<b>"; in x', "nix");
    expect(html).toContain('class="shiki');
    expect(html).toContain("--shiki-token-keyword");
    expect(html).not.toContain("<b>");
  });

  it("renders unknown languages as numbered plain text", async () => {
    const html = await highlight("a <b>\nc\n", null);
    expect(html).toContain('class="shiki');
    expect(html).not.toContain("<b>");
    // the trailing newline doesn't add a third line
    expect(html.match(/class="line"/g)).toHaveLength(2);
  });

  it("numbers every line, including empty ones, without newline text nodes", async () => {
    const html = await highlight("let\n\nin x", "nix");
    expect(html.match(/data-line="\d+"/g)).toEqual([
      'data-line="1"', 'data-line="1"',
      'data-line="2"', 'data-line="2"',
      'data-line="3"', 'data-line="3"',
    ]);
    expect(html).toContain('<a class="ln" data-line="2" aria-label="Line 2"></a>');
    expect(html).not.toMatch(/<\/span>\n<span class="line"/);
  });
});
