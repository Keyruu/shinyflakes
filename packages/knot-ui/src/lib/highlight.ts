// Syntax highlighting with Shiki's fine-grained core: the JavaScript regex
// engine (no wasm), a CSS-variables theme so token colours come from app.css
// and follow the theme picker through light-dark(), and grammars loaded only
// when a file needs one. The single-file build still carries every grammar
// listed here, so the set is deliberately small: overlapping grammars (tsx,
// scss, svelte) fall back to their nearest relative.

import { createCssVariablesTheme, createHighlighterCore, type HighlighterCore, type LanguageInput } from "shiki/core";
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

/** Returns Shiki's `<pre class="shiki">` HTML, or null for unknown languages. */
export async function highlight(source: string, language: Language | null): Promise<string | null> {
  if (!language) return null;
  const shiki = await core();
  if (!shiki.getLoadedLanguages().includes(language)) {
    await shiki.loadLanguage((await grammars[language]()).default);
  }
  return shiki.codeToHtml(source, { lang: language, theme: "knot" });
}
