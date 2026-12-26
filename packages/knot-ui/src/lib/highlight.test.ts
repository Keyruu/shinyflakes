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

  it("returns null for unknown languages", async () => {
    expect(await highlight("plain", null)).toBeNull();
  });
});
