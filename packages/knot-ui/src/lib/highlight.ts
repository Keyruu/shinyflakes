// Syntax highlighting with Shiki's fine-grained core: the JavaScript regex
// engine (no wasm), a CSS-variables theme so token colours come from app.css
// and follow the theme picker through light-dark(), and grammars loaded only
// when a file needs one. The single-file build still carries every grammar
// listed here, so the set is deliberately small: overlapping grammars (tsx,
// scss, svelte) fall back to their nearest relative.

import {
  createCssVariablesTheme,
  createHighlighterCore,
  type HighlighterCore,
  type LanguageInput,
  type ShikiTransformer,
} from "shiki/core";
import { createJavaScriptRegexEngine } from "shiki/engine/javascript";

const grammars = {
  nix: () => import("@shikijs/langs/nix"),
  typescript: () => import("@shikijs/langs/typescript"),
  javascript: () => import("@shikijs/langs/javascript"),
  json: () => import("@shikijs/langs/json"),
  jsonc: () => import("@shikijs/langs/jsonc"),
  css: () => import("@shikijs/langs/css"),
  html: () => import("@shikijs/langs/html"),
  xml: () => import("@shikijs/langs/xml"),
  markdown: () => import("@shikijs/langs/markdown"),
  shellscript: () => import("@shikijs/langs/shellscript"),
  fish: () => import("@shikijs/langs/fish"),
  python: () => import("@shikijs/langs/python"),
  rust: () => import("@shikijs/langs/rust"),
  go: () => import("@shikijs/langs/go"),
  sql: () => import("@shikijs/langs/sql"),
  toml: () => import("@shikijs/langs/toml"),
  yaml: () => import("@shikijs/langs/yaml"),
  hcl: () => import("@shikijs/langs/hcl"),
  lua: () => import("@shikijs/langs/lua"),
  diff: () => import("@shikijs/langs/diff"),
  dockerfile: () => import("@shikijs/langs/dockerfile"),
} satisfies Record<string, () => Promise<{ default: LanguageInput }>>;

export type Language = keyof typeof grammars;

const byExtension: Record<string, Language> = {
  nix: "nix",
  ts: "typescript", mts: "typescript", cts: "typescript",
  tsx: "typescript", jsx: "javascript",
  js: "javascript", mjs: "javascript", cjs: "javascript", qml: "javascript",
  json: "json", webmanifest: "json",
  jsonc: "jsonc",
  css: "css", scss: "css", sass: "css", less: "css",
  html: "html", htm: "html", vue: "html", svelte: "html",
  xml: "xml", svg: "xml",
  md: "markdown", markdown: "markdown",
  sh: "shellscript", bash: "shellscript", zsh: "shellscript",
  fish: "fish",
  py: "python", rs: "rust", go: "go", sql: "sql",
  toml: "toml", yaml: "yaml", yml: "yaml", tf: "hcl", hcl: "hcl",
  lua: "lua", diff: "diff", patch: "diff",
};

const byName: Record<string, Language> = {
  dockerfile: "dockerfile",
  "flake.lock": "json",
  ".bashrc": "shellscript",
  ".zshrc": "shellscript",
  ".profile": "shellscript",
  ".envrc": "shellscript",
};

export function languageFor(path: string): Language | null {
  const name = (path.split("/").pop() || "").toLowerCase();
  if (byName[name]) return byName[name];
  const ext = name.includes(".") ? name.slice(name.lastIndexOf(".") + 1) : "";
  return byExtension[ext] ?? null;
}

const theme = createCssVariablesTheme({ name: "knot", variablePrefix: "--shiki-", fontStyle: true });

let highlighter: Promise<HighlighterCore> | undefined;

const core = () =>
  (highlighter ??= createHighlighterCore({
    themes: [theme],
    langs: [],
    engine: createJavaScriptRegexEngine({ forgiving: true }),
  }));

// Every line becomes a block-level `.line` with its number in `data-line` and a
// leading `.ln` anchor. The number itself is drawn by CSS from the attribute, so
// copying code never copies line numbers. The newline text nodes between lines
// are dropped because block lines already break.
const numbered: ShikiTransformer = {
  name: "knot:line-numbers",
  code(node) {
    node.children = node.children.filter((child) => child.type === "element");
  },
  line(node, line) {
    node.properties["data-line"] = line;
    node.children.unshift({
      type: "element",
      tagName: "a",
      properties: { class: "ln", "data-line": line, "aria-label": `Line ${line}` },
      children: [],
    });
  },
};

/** Returns Shiki's `<pre class="shiki">` HTML with numbered lines; unknown languages render as plain text. */
export async function highlight(source: string, language: Language | null): Promise<string> {
  const shiki = await core();
  if (language && !shiki.getLoadedLanguages().includes(language)) {
    await shiki.loadLanguage((await grammars[language]()).default);
  }
  // a trailing newline would otherwise show up as an extra, empty numbered line
  const text = source.endsWith("\n") ? source.slice(0, -1) : source;
  return shiki.codeToHtml(text, { lang: language ?? "text", theme: "knot", transformers: [numbered] });
}

const escapeHtml = (value: string): string =>
  value.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

/**
 * Highlights a whole file and returns the HTML of each line on its own, so a
 * diff can interleave lines from two versions while keeping multi-line tokens
 * (strings, comments) coloured correctly.
 */
export async function highlightLines(source: string, language: Language | null): Promise<string[]> {
  const shiki = await core();
  if (language && !shiki.getLoadedLanguages().includes(language)) {
    await shiki.loadLanguage((await grammars[language]()).default);
  }
  const text = source.endsWith("\n") ? source.slice(0, -1) : source;
  const { tokens } = shiki.codeToTokens(text, { lang: language ?? "text", theme: "knot" });
  return tokens.map((line) =>
    line
      .map((token) => {
        const style = [
          token.color ? `color:${token.color}` : "",
          token.fontStyle && token.fontStyle & 1 ? "font-style:italic" : "",
          token.fontStyle && token.fontStyle & 2 ? "font-weight:bold" : "",
        ]
          .filter(Boolean)
          .join(";");
        const content = escapeHtml(token.content);
        return style ? `<span style="${style}">${content}</span>` : content;
      })
      .join(""),
  );
}
