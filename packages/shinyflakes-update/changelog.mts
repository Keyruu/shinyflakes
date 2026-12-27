/**
 * Changelogs for update pull requests: release notes and commits from GitHub,
 * commits from other git remotes, and package changes per host through dix.
 */

import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { cmpVersion, httpGet, log, run, type Version } from "./lib.mts";

export interface Change {
  name: string;
  /** Versions as shown. */
  from: string;
  to: string;
  /** `owner/repo` on GitHub. */
  repo: string | null;
  /** Remote to read commits from when it isn't on GitHub. */
  gitUrl?: string;
  /** from and to are versions, so releases may match them. */
  versioned: boolean;
  /** Git revisions or tags, if known. */
  fromRef?: string;
  toRef?: string;
  /** Only commits touching these folders. */
  paths?: string[];
  /** Don't list commits, only link them. */
  linkOnly?: boolean;
}

export interface Release {
  tag_name: string;
  html_url: string;
  body?: string | null;
  prerelease?: boolean;
  draft?: boolean;
}

interface Commit {
  sha: string;
  subject: string;
}

// Tangled allows 65536 graphemes, and one argument of a process may only have
// 128 KiB; counting bytes stays below both. The rest is for the body's frame.
const MAX_TOTAL = 55_000;
const MAX_CHANGE = 14_000;
const MAX_RELEASE = 6_000;
const MAX_COMMITS = 50;
const MAX_PACKAGES = 150;

const API = "https://api.github.com/repos";

const bytes = (s: string) => Buffer.byteLength(s);

export function repoOfUrl(text: string): string | null {
  return /\bgithub\.com[/:]([\w.-]+\/[\w.-]+?)(?:\.git)?(?:[/#?"\s]|$)/.exec(text)?.[1] ?? null;
}

// --------------------------------------------------------------------------
// text

function escapeHtml(s: string): string {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

/** `#123` means nothing outside the upstream repository, so link it. */
function linkRefs(text: string, repo: string): string {
  return text.replace(/(^|[\s(,])#(\d+)\b/gm, (_, pre, n) => `${pre}[#${n}](https://github.com/${repo}/issues/${n})`);
}

/** Cut at a line end and close what the cut left open. */
export function truncate(text: string, max: number): string {
  if (bytes(text) <= max) return text;
  const kept: string[] = [];
  let size = 0;
  for (const line of text.split("\n")) {
    size += bytes(line) + 1;
    if (size > max) break;
    kept.push(line);
  }
  let fence = "";
  for (const line of kept) {
    const m = /^\s*(`{3,}|~{3,})/.exec(line)?.[1];
    if (m && !fence) fence = m;
    else if (m?.startsWith(fence)) fence = "";
  }
  if (fence) kept.push(fence);
  const count = (re: RegExp) => (kept.join("\n").match(re) ?? []).length;
  const open = count(/<details\b/gi) - count(/<\/details>/gi);
  for (let i = 0; i < open; i++) kept.push("", "</details>");
  return [...kept, "", "*(shortened)*"].join("\n");
}

function releaseNotes(release: Release, repo: string): string {
  const text = (release.body ?? "").replace(/\r/g, "").replace(/<!--[\s\S]*?-->/g, "").trim();
  // leave code blocks alone
  const linked = text
    .split(/(^```[\s\S]*?^```)/m)
    .map((part, i) => (i % 2 ? part : linkRefs(part, repo)))
    .join("");
  return `#### [${release.tag_name}](${release.html_url})\n\n${truncate(linked, MAX_RELEASE) || "*No release notes.*"}`;
}

function details(summary: string, content: string): string {
  return `<details>\n<summary>${summary}</summary>\n\n${content}\n\n</details>`;
}

// --------------------------------------------------------------------------
// releases

function splitVersion(tag: string): { prefix: string; nums: Version } | null {
  const m = /^(\D*)(\d+(?:\.\d+)*)/.exec(tag);
  return m && { prefix: m[1], nums: m[2].split(".").map(Number) };
}

function sameVersion(a: Version, b: Version): boolean {
  return Array.from({ length: Math.max(a.length, b.length) }, (_, i) => (a[i] ?? 0) === (b[i] ?? 0)).every(Boolean);
}

/**
 * Releases after `from` up to `to`, newest first. Image tags and release tags
 * differ in their prefix (`release-4.0.1` and `v4.0.1`), so the release of
 * `to` decides which prefix counts. A short tag such as `1.9` covers `1.9.x`.
 */
export function releasesBetween(releases: Release[], from: string, to: string): Release[] {
  const oldV = splitVersion(from)?.nums;
  const newV = splitVersion(to)?.nums;
  if (!oldV || !newV) return [];
  const parsed = releases.flatMap((release) => {
    const v = release.draft ? null : splitVersion(release.tag_name);
    return v ? [{ release, prefix: v.prefix, full: v.nums, nums: v.nums.slice(0, newV.length) }] : [];
  });
  const rank = (p: (typeof parsed)[number]) => (p.release.prerelease ? 2 : 0) + (["", "v"].includes(p.prefix) ? 0 : 1);
  const target = parsed.filter((p) => sameVersion(p.nums, newV)).sort((a, b) => rank(a) - rank(b))[0];
  if (!target) return [];
  return parsed
    .filter(
      (p) =>
        p === target ||
        (p.prefix === target.prefix &&
          !p.release.prerelease &&
          cmpVersion(p.nums, oldV) > 0 &&
          !sameVersion(p.nums, oldV) &&
          (cmpVersion(p.nums, newV) <= 0 || sameVersion(p.nums, newV))),
    )
    .sort((a, b) => cmpVersion(b.full, a.full))
    .map((p) => p.release);
}

async function getJson(url: string): Promise<any> {
  return (await httpGet(url, true)).json();
}

async function fetchReleases(repo: string, from: string, to: string): Promise<Release[]> {
  const all: Release[] = [];
  // projects with nightly releases push the interesting ones off the first page
  for (let page = 1; page <= 3; page++) {
    const batch = (await getJson(`${API}/${repo}/releases?per_page=100&page=${page}`)) as Release[];
    all.push(...batch);
    const oldV = splitVersion(from)?.nums;
    const reached = oldV && all.some((r) => sameVersion(splitVersion(r.tag_name)?.nums ?? [], oldV));
    if (batch.length < 100 || reached) break;
  }
  return releasesBetween(all, from, to);
}

// --------------------------------------------------------------------------
// commits

function commitList(commits: Commit[], total: number, link: (sha: string) => string, repo: string | null): string {
  const lines = commits.slice(0, MAX_COMMITS).map((c) => {
    const subject = escapeHtml(c.subject);
    return `- ${link(c.sha)} ${repo ? linkRefs(subject, repo) : subject}`;
  });
  if (total > lines.length) lines.push(`- … and ${total - lines.length} more`);
  return lines.join("\n");
}

const githubLink = (repo: string) => (sha: string) =>
  `[\`${sha.slice(0, 8)}\`](https://github.com/${repo}/commit/${sha})`;

function fromApi(commits: any[]): Commit[] {
  return commits
    .filter((c) => c.parents.length < 2)
    .map((c) => ({ sha: c.sha, subject: c.commit.message.split("\n")[0] }));
}

async function comparedCommits(repo: string, from: string, to: string): Promise<string> {
  const range = `${encodeURIComponent(from)}...${encodeURIComponent(to)}`;
  const cmp = await getJson(`${API}/${repo}/compare/${range}`);
  const commits = fromApi(cmp.commits).reverse();
  const merges = cmp.commits.length - commits.length;
  const note = cmp.behind_by ? `*${cmp.behind_by} commits of the old version are not in the new one.*\n\n` : "";
  return note + commitList(commits, cmp.total_commits - merges, githubLink(repo), repo);
}

async function folderCommits(repo: string, path: string, from: string, to: string): Promise<string> {
  const since = (await getJson(`${API}/${repo}/commits/${from}`)).commit.committer.date;
  const query = new URLSearchParams({ path, sha: to, since, per_page: "100" });
  const found = ((await getJson(`${API}/${repo}/commits?${query}`)) as any[]).filter((c) => c.sha !== from);
  const commits = fromApi(found);
  return `**${path}**\n\n${commitList(commits, commits.length, githubLink(repo), repo) || "No changes."}`;
}

/** Reads the log of any public git remote; never uses stored credentials. */
function remoteCommits(url: string, from: string, to: string): string {
  const dir = mkdtempSync(join(tmpdir(), "shinyflakes-changelog-"));
  const git = (...args: string[]) => {
    const res = spawnSync("git", ["-c", "credential.helper=", ...args], {
      encoding: "utf8",
      env: { ...process.env, GIT_TERMINAL_PROMPT: "0" },
      maxBuffer: 1 << 28,
      timeout: 120_000,
    });
    if (res.status !== 0) throw new Error(`git ${args[0]} ${url}: ${(res.stderr || String(res.error)).slice(-500)}`);
    return res.stdout.trim();
  };
  try {
    git("clone", "--quiet", "--bare", "--filter=tree:0", "--", url, dir);
    const commits = git("--git-dir", dir, "log", "--no-merges", "--format=%H%x09%s", `${from}..${to}`)
      .split("\n")
      .filter(Boolean)
      .map((l) => ({ sha: l.slice(0, l.indexOf("\t")), subject: l.slice(l.indexOf("\t") + 1) }));
    return commitList(commits, commits.length, (sha) => `\`${sha.slice(0, 8)}\``, null);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

// --------------------------------------------------------------------------
// changes

function linkOf(c: Change): string | null {
  if (c.repo && c.fromRef && c.toRef) return `https://github.com/${c.repo}/compare/${c.fromRef}...${c.toRef}`;
  if (c.repo) return `https://github.com/${c.repo}/releases`;
  return c.gitUrl ?? null;
}

/** Tries one source; a missing changelog is never worth failing for. */
async function attempt(name: string, fn: () => string | Promise<string>): Promise<string> {
  try {
    return await fn();
  } catch (e) {
    log(`    warn: changelog of ${name}: ${(e as Error).message}`);
    return "";
  }
}

async function changeNotes(c: Change): Promise<string> {
  const { repo, gitUrl, fromRef, toRef } = c;
  if (c.linkOnly) return "";
  if (repo && c.versioned) {
    const notes = await attempt(c.name, async () =>
      (await fetchReleases(repo, c.from, c.to)).map((r) => releaseNotes(r, repo)).join("\n\n"),
    );
    if (notes) return notes;
  }
  if (!fromRef || !toRef || fromRef === toRef) return "";
  if (repo && c.paths) {
    const parts: string[] = [];
    for (const p of c.paths) parts.push(await attempt(c.name, () => folderCommits(repo, p, fromRef, toRef)));
    return parts.filter(Boolean).join("\n\n");
  }
  if (repo) return attempt(c.name, () => comparedCommits(repo, fromRef, toRef));
  if (gitUrl) return attempt(c.name, () => remoteCommits(gitUrl, fromRef, toRef));
  return "";
}

/** The changelog part of a pull request body; what doesn't fit is only linked. */
export async function renderChanges(changes: Change[], packages = ""): Promise<string> {
  const out = packages ? [packages] : [];
  let size = bytes(packages);
  if (changes.length) out.push("### Changelog");
  for (const c of changes) {
    const title = `<b>${escapeHtml(c.name)}</b> <code>${escapeHtml(c.from)}</code> → <code>${escapeHtml(c.to)}</code>`;
    const link = linkOf(c);
    const more = link ? `[${link.replace(/^https:\/\/(github\.com\/)?/, "").replace(/\b([0-9a-f]{12})[0-9a-f]{28}\b/g, "$1")}](${link})` : "";
    const notes = truncate(await changeNotes(c), MAX_CHANGE);
    let section = notes ? details(title, [more, notes].filter(Boolean).join("\n\n")) : `${title}${more && `: ${more}`}`;
    if (size + bytes(section) > MAX_TOTAL) section = `${title}${more && `: ${more}`} *(too long to include)*`;
    size += bytes(section) + 2;
    out.push(section);
  }
  return out.join("\n\n");
}

// --------------------------------------------------------------------------
// packages

interface DixVersion {
  name: string | null;
}

interface DixDiff {
  name: string;
  kind: string;
  selection: string;
  versions: { kind: string; version?: DixVersion; old?: DixVersion; new?: DixVersion }[];
}

/** Helper derivations that repeat the version of their package. */
const DUPLICATE =
  /^(nixos-system|security-wrapper|vimplugin-nvim-treesitter-(grammar|queries))-|-(go-modules|vendor|vendor-staging|(fish|bash|zsh)-completions|zstd)$/;
/** Sources and generated files, whose versions repeat their package's or mean nothing. */
const NOT_A_PACKAGE =
  /(^|-)source$|\.(tar(\.\w+)?|tgz|tbz2?|txz|zip|crate|gem|whl|jar|patch|diff|deb|rpm|xpi|vsix|service|socket|timer|conf|json|toml|ya?ml|sh|txt|lock)(\?.*)?$/;

/**
 * A dix snapshot of a system that was only evaluated. The real closure is
 * unknown without building, so this lists the derivations it needs, build
 * dependencies included. What the system and Home Manager profiles link
 * directly counts as selected.
 */
function snapshot(drv: string): string {
  const query = (...args: string[]) => run(["nix-store", "--query", ...args]).split("\n").filter(Boolean);
  const isPackage = (p: string) => {
    const name = p.slice("/nix/store/".length + 33, -".drv".length);
    return !NOT_A_PACKAGE.test(name) && !DUPLICATE.test(name);
  };
  const closure = query("--requisites", drv).filter((p) => p.endsWith(".drv"));
  const profiles = closure.filter((p) => /-(system-path|home-manager-path)\.drv$/.test(p));
  const selected = profiles.length ? query("--references", ...profiles).filter((p) => p.endsWith(".drv")) : [];
  return JSON.stringify({
    version: 1,
    path: drv,
    closure: closure.filter(isPackage).map((path) => ({ path, narSize: 0 })),
    selected: [...new Set(selected.filter(isPackage))],
  });
}

function dix(oldDrv: string, newDrv: string): DixDiff[] {
  const dir = mkdtempSync(join(tmpdir(), "shinyflakes-dix-"));
  try {
    const [a, b] = [join(dir, "old.json"), join(dir, "new.json")];
    writeFileSync(a, snapshot(oldDrv));
    writeFileSync(b, snapshot(newDrv));
    return JSON.parse(run(["dix", "diff", "--output", "json", a, b])).diffs;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function versionText(d: DixDiff): string {
  const show = (v?: DixVersion) => v?.name ?? "(no version)";
  return d.versions
    .flatMap((v) => {
      if (v.kind === "changed") return [`${show(v.old)} → ${show(v.new)}`];
      if (v.kind === "added") return [`added ${show(v.version)}`];
      if (v.kind === "removed") return [`removed ${show(v.version)}`];
      return [];
    })
    .join(", ");
}

/** Merges the hosts' dix reports: one line per package and change. */
export function renderPackages(perHost: Map<string, DixDiff[]>): string {
  const lines = new Map<string, { hosts: string[]; selected: boolean }>();
  for (const [host, diffs] of perHost) {
    for (const d of diffs) {
      const text = d.kind === "version" ? versionText(d) : "";
      if (!text) continue;
      const key = `\`${d.name}\` ${text}`;
      const line = lines.get(key) ?? { hosts: [], selected: false };
      line.hosts.push(host);
      line.selected ||= d.selection !== "Unselected";
      lines.set(key, line);
    }
  }
  const list = (selected: boolean) => {
    const found = [...lines].filter(([, l]) => l.selected === selected).sort(([a], [b]) => a.localeCompare(b));
    const shown = found.slice(0, MAX_PACKAGES).map(([key, l]) => {
      return `- ${key}` + (l.hosts.length === perHost.size ? "" : ` (${l.hosts.join(", ")})`);
    });
    if (found.length > shown.length) shown.push(`- … and ${found.length - shown.length} more`);
    return { count: found.length, text: shown.join("\n") };
  };
  const installed = list(true);
  const rest = list(false);
  const out = [`### Packages\n\nCompared with dix on ${[...perHost.keys()].join(", ")}, without building them.`];
  if (installed.count) out.push(details(`<b>${installed.count} installed packages</b>`, installed.text));
  if (rest.count) out.push(details(`<b>${rest.count} services and dependencies</b>, including build-time ones`, rest.text));
  if (out.length === 1) out.push("No package versions change.");
  return out.join("\n\n");
}

export function packageChanges(before: Map<string, string>, after: Map<string, string>): string {
  const perHost = new Map<string, DixDiff[]>();
  for (const [host, drv] of after) {
    const old = before.get(host);
    if (old) perHost.set(host, dix(old, drv));
  }
  return perHost.size ? renderPackages(perHost) : "";
}
