// READMEs and pull request bodies are untrusted markdown: marked renders it
// and DOMPurify strips anything that could run script before it is inserted.
//
// Relative links and images point into the repository, not at this site, so
// they're rewritten against the file's repo, ref and folder: links become
// in-app routes, and images get a `data-repo-path` that Markdown.svelte loads
// through the knot (with the viewer's token for private repos).

import DOMPurify from "dompurify";
import { Marked } from "marked";
import { enc, pathSuffix } from "./format.ts";
import { headingSuffix } from "./route.ts";

const marked = new Marked({ gfm: true, breaks: false, async: false });

/** Where a markdown document lives, so relative URLs can be resolved. */
export interface MarkdownBase {
  repo: string;
  ref: string;
  /** the folder of the markdown file, "" for the repo root */
  dir: string;
}

// a scheme (https:, mailto:, data:…), protocol-relative or fragment-only URL
const NOT_RELATIVE = /^(?:[a-z][a-z0-9+.-]*:|\/\/|#)/i;

/** Resolves `href` against `dir` to a repo path; a leading "/" means the repo root. */
export function resolveRepoPath(dir: string, href: string): string {
  const url = new URL(href, `https://repo.invalid/${dir ? `${dir}/` : ""}`);
  return decodeURIComponent(url.pathname).replace(/^\/+/, "");
}

/** GitHub's heading anchor: lowercase, punctuation dropped, spaces to hyphens. */
export function slug(text: string): string {
  return text.trim().toLowerCase().replace(/[^\p{L}\p{N}\p{M} _-]/gu, "").replace(/ /g, "-");
}

// heading ids are prefixed so they can't clobber globals or the page's own ids
export const ANCHOR_PREFIX = "user-content-";

// set for the duration of one synchronous sanitize call
let base: MarkdownBase | null = null;
let slugs = new Map<string, number>();

DOMPurify.addHook("afterSanitizeAttributes", (node) => {
  if (node.tagName === "A" && node.getAttribute("href")) {
    const href = node.getAttribute("href")!;
    if (base && !NOT_RELATIVE.test(href)) {
      const fragment = new URL(href, "https://repo.invalid/").hash.slice(1);
      const heading = fragment ? slug(decodeURIComponent(fragment)) : null;
      node.setAttribute("href", `#/r/${enc(base.repo)}/${enc(base.ref)}${pathSuffix(resolveRepoPath(base.dir, href))}${headingSuffix(heading)}`);
      return;
    }
    // in-page anchors would fight the hash router: Markdown.svelte points them
    // at the page it shows them on and scrolls instead
    if (href.startsWith("#")) {
      node.setAttribute("data-anchor", slug(decodeURIComponent(href.slice(1))));
      node.setAttribute("href", base ? `#/r/${enc(base.repo)}/${enc(base.ref)}${pathSuffix(base.dir)}` : "#/");
      return;
    }
    node.setAttribute("target", "_blank");
    node.setAttribute("rel", "noopener noreferrer");
  }
  if (/^H[1-6]$/.test(node.tagName)) {
    const id = slug(node.textContent ?? "");
    const seen = slugs.get(id) ?? 0;
    slugs.set(id, seen + 1);
    node.setAttribute("id", ANCHOR_PREFIX + (seen ? `${id}-${seen}` : id));
  }
  if (node.tagName === "IMG") {
    const src = node.getAttribute("src");
    if (src && base && !NOT_RELATIVE.test(src)) {
      node.setAttribute("data-repo-path", resolveRepoPath(base.dir, src));
      // the browser would otherwise request it from this site and 404
      node.removeAttribute("src");
    }
    node.setAttribute("loading", "lazy");
    // sites with hotlink protection reject image requests whose Referer is this knot
    node.setAttribute("referrerpolicy", "no-referrer");
  }
  // <picture> sources with repo-relative srcsets can't be loaded; the <img> fallback is
  if (node.tagName === "SOURCE" && base && !NOT_RELATIVE.test(node.getAttribute("srcset") || "https:")) {
    node.remove();
  }
});

export function renderMarkdown(source: string, where?: MarkdownBase): string {
  const html = marked.parse(source) as string;
  base = where ?? null;
  slugs = new Map();
  try {
    return DOMPurify.sanitize(html, { USE_PROFILES: { html: true } });
  } finally {
    base = null;
  }
}
