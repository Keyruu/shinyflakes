/**
 * Renovate-like updater for Shinyflakes that publishes `update/*` branches.
 *
 * Every group is regenerated from a fresh base each run, committed by a bot
 * identity and pushed to `<prefix><group>`. A branch whose tree is unchanged is
 * left alone, so reruns don't churn. Each pushed branch gets a Tangled pull
 * request through the `tangled` CLI. See docs/updates.md.
 */

import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { join, relative, resolve, sep } from "node:path";
import { parseArgs } from "node:util";
import { type Change, packageChanges, renderChanges, repoOfUrl } from "./changelog.mts";
import {
  cmpVersion,
  fixCommits,
  FLAKE,
  git,
  gitMaybe,
  httpGet,
  log,
  outputTail,
  parseToml,
  remoteBranches,
  resetTo,
  run,
  type Toml,
  patchId,
  TRANSIENT_RE,
  type Version,
} from "./lib.mts";
import { type Label, markers, Pulls } from "./pulls.mts";

const UPDATE_COMMENT_RE = /^\s*#\s*update:\s*(.*?)\s*$/;

/** POSIX-shell-like word splitting with quotes and backslashes (like Python's shlex.split). */
function shlexSplit(s: string): string[] {
  const words: string[] = [];
  let word = "";
  let inWord = false;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (/\s/.test(c)) {
      if (inWord) words.push(word);
      word = "";
      inWord = false;
    } else if (c === "'") {
      const end = s.indexOf("'", i + 1);
      if (end < 0) throw new Error(`unterminated quote in: ${s}`);
      word += s.slice(i + 1, end);
      i = end;
      inWord = true;
    } else if (c === '"') {
      i++;
      for (; i < s.length && s[i] !== '"'; i++) {
        if (s[i] === "\\" && i + 1 < s.length && '"\\$`\n'.includes(s[i + 1])) i++;
        word += s[i];
      }
      if (i >= s.length) throw new Error(`unterminated quote in: ${s}`);
      inWord = true;
    } else if (c === "\\" && i + 1 < s.length) {
      word += s[++i];
      inWord = true;
    } else {
      word += c;
      inWord = true;
    }
  }
  if (inWord) words.push(word);
  return words;
}

/** `key=value` pairs of an update comment; values may be shell-quoted. */
function parseAttrs(text: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const kv of shlexSplit(text)) {
    const i = kv.indexOf("=");
    if (i >= 0) out[kv.slice(0, i)] = kv.slice(i + 1);
  }
  return out;
}

/** Bodies of the `# update:` comments directly above line i, top to bottom. */
function commentsAbove(lines: string[], i: number): string[] {
  const found: string[] = [];
  for (let j = i - 1; j >= 0; j--) {
    const m = UPDATE_COMMENT_RE.exec(lines[j]);
    if (!m) break;
    found.unshift(m[1]);
  }
  return found;
}

/** `*.nix` files below base, relative to repo, sorted by path components. */
function nixFiles(repo: string, base: string): string[] {
  const root = join(repo, base);
  let entries: string[];
  try {
    entries = readdirSync(root, { recursive: true, encoding: "utf8" });
  } catch {
    return [];
  }
  return entries
    .filter((e) => e.endsWith(".nix") && statSync(join(root, e)).isFile())
    .map((e) => relative(repo, join(root, e)))
    .sort((a, b) => cmpParts(a.split(sep), b.split(sep)));
}

function cmpParts(a: string[], b: string[]): number {
  for (let i = 0; i < Math.min(a.length, b.length); i++) {
    if (a[i] !== b[i]) return a[i] < b[i] ? -1 : 1;
  }
  return a.length - b.length;
}

function escapeRe(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function sanitize(s: string): string {
  return s
    .toLowerCase()
    .replace(/[^a-z0-9._-]+/g, "-")
    .replace(/^[-.]+|[-.]+$/g, "");
}

function stem(path: string): string {
  const name = path.split(sep).pop()!;
  const dot = name.lastIndexOf(".");
  return dot > 0 ? name.slice(0, dot) : name;
}

// --------------------------------------------------------------------------
// versions

const VERSION_RE = /^(\D*?)(\d+(?:\.\d+)*)(.*)$/;

/** Split a tag into (prefix, component count, suffix, numbers). */
function shape(tag: string): { key: string; nums: Version } | null {
  const m = VERSION_RE.exec(tag);
  if (!m) return null;
  const nums = m[2].split(".").map(Number);
  return { key: JSON.stringify([m[1], nums.length, m[3]]), nums };
}

/** Build numbers and years don't say anything about compatibility. */
function isMajor({ from, to, versioned }: Change): boolean {
  const [old, now] = [shape(from)?.nums, shape(to)?.nums];
  return versioned && !!old && !!now && old.length > 1 && now[0] < 2000 && now[0] > old[0];
}

/**
 * Highest candidate of the same shape as current, strictly newer.
 *
 * Without a tagRegex, a candidate must share the current tag's prefix, suffix
 * and number of components, so `v1.2.3` never moves to `v1.3.0-rc1` or
 * `1.3.0-alpine`. A tagRegex is anchored at the start and compares its numeric
 * capture groups in order.
 */
function newest(current: string, candidates: string[], allowMajor: boolean, tagRegex: string | null): string | null {
  let key: (t: string) => Version | null;
  if (tagRegex) {
    const pat = new RegExp(tagRegex, "y");
    key = (t) => {
      pat.lastIndex = 0;
      const m = pat.exec(t);
      return m ? m.slice(1).map((g) => (g === undefined ? 0 : Number(g))) : null;
    };
  } else {
    const s = shape(current);
    if (!s) return null;
    key = (t) => {
      const c = shape(t);
      return c && c.key === s.key ? c.nums : null;
    };
  }
  const cur = key(current);
  if (!cur) return null;
  let best: string | null = null;
  let bestV = cur;
  for (const t of candidates) {
    const v = key(t);
    if (!v || cmpVersion(v, bestV) <= 0 || (!allowMajor && v[0] !== cur[0])) continue;
    best = t;
    bestV = v;
  }
  return best;
}

// --------------------------------------------------------------------------
// data sources

async function latestGithubRelease(repo: string, current: string): Promise<string | null> {
  const releases = (await (await httpGet(`https://api.github.com/repos/${repo}/releases?per_page=50`, true)).json()) as {
    tag_name: string;
    prerelease?: boolean;
    draft?: boolean;
  }[];
  const tags = releases.filter((r) => !r.prerelease && !r.draft).map((r) => r.tag_name);
  return newest(current, tags, true, null);
}

async function latestGo(module: string, current: string): Promise<string | null> {
  const escaped = module.replace(/[A-Z]/g, (c) => "!" + c.toLowerCase());
  const text = await (await httpGet(`https://proxy.golang.org/${escaped}/@v/list`, false)).text();
  return newest(current, text.split(/\s+/).filter(Boolean), true, null);
}

function latestGitRef(url: string, branch: string): string {
  return run(["git", "ls-remote", "--exit-code", url, `refs/heads/${branch}`]).split(/\s+/)[0];
}

/** skopeo wrapper; caches per run to stay friendly to rate limits. */
class Registry {
  private tagCache = new Map<string, string[]>();
  private rawCache = new Map<string, Buffer>();

  tags(repo: string): string[] {
    let tags = this.tagCache.get(repo);
    if (!tags) {
      tags = JSON.parse(run(["skopeo", "list-tags", "--retry-times", "3", `docker://${repo}`])).Tags as string[];
      this.tagCache.set(repo, tags);
    }
    return tags;
  }

  raw(ref: string): Buffer {
    let raw = this.rawCache.get(ref);
    if (!raw) {
      const res = spawnSync("skopeo", ["inspect", "--retry-times", "3", "--raw", `docker://${ref}`], {
        maxBuffer: 1 << 28,
      });
      if (res.error) throw res.error;
      if (res.status !== 0) throw new Error(`skopeo inspect ${ref}: ${res.stderr.toString().slice(-500)}`);
      raw = res.stdout;
      this.rawCache.set(ref, raw);
    }
    return raw;
  }

  // The digest of the raw top-level manifest is the index digest for
  // multi-arch images, which is what pins every platform at once.
  digest(ref: string): string {
    return "sha256:" + createHash("sha256").update(this.raw(ref)).digest("hex");
  }

  platforms(ref: string): Set<string> {
    const doc = JSON.parse(this.raw(ref).toString());
    if (doc.manifests) {
      return new Set(
        (doc.manifests as { platform?: { os?: string; architecture?: string } }[])
          .filter((m) => m.platform?.os !== undefined && m.platform.os !== "unknown")
          .map((m) => `${m.platform!.os}/${m.platform!.architecture}`),
      );
    }
    const cfg = JSON.parse(run(["skopeo", "inspect", "--retry-times", "3", "--raw", "--config", `docker://${ref}`]));
    return new Set([`${cfg.os ?? "linux"}/${cfg.architecture ?? "amd64"}`]);
  }

  labels(ref: string): Record<string, string> {
    const args = ["--override-os", "linux", "--override-arch", "amd64", "inspect", "--retry-times", "3", "--config"];
    // skopeo refuses a tag next to a digest
    return JSON.parse(run(["skopeo", ...args, `docker://${ref.replace(/:[^:@/]+@/, "@")}`])).config?.Labels ?? {};
  }
}

// --------------------------------------------------------------------------
// groups

interface Group {
  name: string;
  kind: string;
  title: string;
  /** Edits the checkout; null if there is nothing to do. */
  apply: (wt: string) => Promise<Update | null>;
  details: string[];
  /** Compare the hosts' packages in the pull request. */
  diffHosts?: boolean;
}

interface Update {
  /** The commit subject. */
  subject: string;
  changes: Change[];
  /** Why the update doesn't evaluate or build; it's pushed anyway, to be fixed on its branch. */
  problem?: string | null;
}

/** The error of a check the update fails. Transient failures are thrown, so the group is retried on the next run. */
async function problemOf(check: () => unknown): Promise<string | null> {
  try {
    await check();
    return null;
  } catch (e) {
    const message = (e as Error).message;
    if (TRANSIENT_RE.test(message)) throw e;
    log(`    broken: ${message}`);
    return message;
  }
}

function nixBuild(repo: string, attr: string): void {
  run(["nix", "build", "--no-link", `${FLAKE}#${attr}`], repo);
}

function isDirty(repo: string): boolean {
  return git(repo, "status", "--porcelain", "--untracked-files=no") !== "";
}

// --- Hydra -------------------------------------------------------------------

const HYDRA_SYSTEM = "x86_64-linux";

interface UncachedDrv {
  drv: string;
  name: string;
  /** Hash parts of the output paths. */
  outputs: string[];
}

/** Packages the checks would build here because no cache has them. */
function uncachedDrvs(repo: string): UncachedDrv[] {
  const checks = `${FLAKE}#checks.${HYDRA_SYSTEM}`;
  const names = JSON.parse(run(["nix", "eval", "--json", checks, "--apply", "builtins.attrNames"], repo)) as string[];
  const nix = (args: string[], input?: string) => {
    const res = spawnSync("nix", args, { cwd: repo, encoding: "utf8", maxBuffer: 1 << 30, input });
    if (res.status !== 0) throw new Error(`nix ${args.join(" ")} failed (${res.status}):\n${outputTail(res.stderr ?? "")}`);
    return res;
  };
  const drvs = new Set<string>();
  // one host per process: evaluating all of them at once needs too much memory
  for (const name of names) {
    // the plan goes to stderr
    const plan = nix(["build", "--dry-run", "--no-link", `${checks}.${name}`]).stderr;
    for (const m of plan.matchAll(/^\s+(\/nix\/store\/\S+\.drv)$/gm)) drvs.add(m[1]);
  }
  if (!drvs.size) return [];

  const shown = JSON.parse(nix(["derivation", "show", "--stdin"], [...drvs].join("\n")).stdout);
  const found: UncachedDrv[] = [];
  for (const [path, d] of Object.entries((shown.derivations ?? shown) as Record<string, any>)) {
    const attrs = { ...d.env, ...d.structuredAttrs };
    const outputs = Object.values(d.outputs ?? {}) as { path?: string; hash?: string }[];
    // Config files and wrappers are always built locally, cached or not, and
    // downloads are cheap; neither says anything about Hydra.
    if ([true, "1"].includes(attrs.preferLocalBuild) || [false, ""].includes(attrs.allowSubstitutes)) continue;
    if (outputs.some((o) => o.hash)) continue;
    const drv = path.split("/").pop()!;
    found.push({
      drv,
      name: drv.slice(33, -".drv".length),
      outputs: outputs.flatMap((o) => (o.path ? [o.path.split("/").pop()!.slice(0, 32)] : [])),
    });
  }
  return found;
}

/** Whether a URL exists; retries when the server refuses or is unreachable. */
async function urlExists(url: string): Promise<boolean> {
  let last = "";
  for (let attempt = 0; attempt < 4; attempt++) {
    if (attempt) await new Promise((r) => setTimeout(r, 2000 * 2 ** attempt));
    try {
      const res = await fetch(url, {
        method: "HEAD",
        headers: { "User-Agent": "shinyflakes-update" },
        signal: AbortSignal.timeout(30_000),
      });
      if (res.ok) return true;
      if (res.status === 404) return false;
      last = String(res.status);
    } catch (e) {
      last = String(e);
    }
  }
  throw new Error(`HEAD ${url}: ${last}`);
}

/**
 * Packages that failed on Hydra. Hydra has a log for everything it built, but
 * only successful builds reach the cache: a log without a cached output means
 * the build failed there. Our own and patched packages have no log.
 */
async function hydraFailures(repo: string, ignore: string[]): Promise<string[]> {
  const ignored = ignore.map((re) => new RegExp(re));
  const queue = uncachedDrvs(repo).filter((d) => !ignored.some((re) => re.test(d.name)));
  const total = queue.length;
  const failed = new Set<string>();
  const unknown: string[] = [];
  const worker = async () => {
    for (let d = queue.pop(); d; d = queue.pop()) {
      try {
        if (!(await urlExists(`https://hydra.nixos.org/log/${d.drv}`))) continue;
        const cached = await Promise.all(d.outputs.map((h) => urlExists(`https://cache.nixos.org/${h}.narinfo`)));
        if (cached.includes(false)) failed.add(d.name);
      } catch (e) {
        unknown.push(`${d.name} (${e instanceof Error ? e.message : e})`);
      }
    }
  };
  await Promise.all(Array.from({ length: 3 }, worker));
  log(`    Hydra: checked ${total} uncached packages, ${failed.size} failed there`);
  if (unknown.length) log(`    warn: no answer for ${unknown.length} packages, e.g. ${unknown[0]}`);
  return [...failed].sort();
}

// --- tack ------------------------------------------------------------------

/** Pins whose revision differs between two versions of the lock file. */
function pinChanges(before: Toml, after: Toml): Change[] {
  const changes: Change[] = [];
  for (const [name, pin] of Object.entries(after)) {
    const old = before[name];
    if (name.startsWith("$") || !old?.rev || !pin.rev || old.rev === pin.rev) continue;
    const nixpkgs = pin.type === "tarball" && /^https:\/\/(releases|channels)\.nixos\.org\//.test(pin.url);
    changes.push({
      name,
      from: old.version ?? old.rev.slice(0, 12),
      to: pin.version ?? pin.rev.slice(0, 12),
      repo: nixpkgs ? "NixOS/nixpkgs" : pin.type === "github" ? `${pin.owner}/${pin.repo}` : null,
      gitUrl: pin.type === "git" ? pin.url : undefined,
      versioned: Boolean(old.version && pin.version && old.version !== pin.version),
      fromRef: old.rev,
      toRef: pin.rev,
      // thousands of commits; the hosts' package changes say more
      linkOnly: nixpkgs,
    });
  }
  return changes;
}

function tackGroups(repo: string, cfg: Toml): Group[] {
  if (cfg.enabled === false) return [];
  const pins = parseToml(readFileSync(join(repo, ".tack/pins.toml"), "utf8"));
  let names = Object.keys(pins.inputs ?? {});
  const wanted = cfg.groups ?? "all";
  if (wanted !== "all") names = names.filter((n) => wanted.includes(n));
  names = names.filter((n) => !(cfg.exclude ?? []).includes(n));
  const after: Toml = cfg.after ?? {};
  const hydra: Toml = cfg.hydra ?? {};
  const lock = ".tack/pins.lock.json";
  return names.map((name) => ({
    name: `tack-${name}`,
    kind: "tack",
    title: `tack group ${name}`,
    details: [],
    diffHosts: (cfg.dix?.groups ?? []).includes(name),
    apply: async (wt) => {
      run(["tack", "update", name], wt);
      if (!isDirty(wt)) return null;
      let broken: string[] = [];
      const problem = await problemOf(async () => {
        for (const cmd of (after[name]?.commands ?? []) as string[][]) run(cmd, wt);
        // evaluates every host
        if ((hydra.groups ?? []).includes(name)) broken = await hydraFailures(wt, hydra.ignore ?? []);
      });
      if (broken.length) throw new Error(`not pushed, these packages failed on Hydra: ${broken.join(", ")}`);
      return {
        problem,
        subject: `chore(deps): tack update ${name}`,
        changes: pinChanges(
          JSON.parse(git(wt, "show", `HEAD:${lock}`)),
          JSON.parse(readFileSync(join(wt, lock), "utf8")),
        ),
      };
    },
  }));
}

// --- annotations -------------------------------------------------------------

const ANNOTATION_RE = /#\s*update:\s*(?<attrs>[^\n]*)\n(?<indent>\s*)(?<key>\w+)\s*=\s*"(?<value>[^"]+)"/g;

interface Annotation {
  file: string;
  datasource: string;
  dep: string;
  branch: string | null;
  /** Folder of a monorepo the changelog is limited to. */
  path: string | null;
  key: string;
  value: string;
}

function findAnnotations(repo: string, paths: string[]): Annotation[] {
  const found: Annotation[] = [];
  for (const base of paths) {
    for (const file of nixFiles(repo, base)) {
      for (const m of readFileSync(join(repo, file), "utf8").matchAll(ANNOTATION_RE)) {
        const attrs = parseAttrs(m.groups!.attrs);
        if (!attrs.datasource || !attrs.depName) continue;
        found.push({
          file,
          datasource: attrs.datasource,
          dep: attrs.depName,
          branch: attrs.branch ?? null,
          path: attrs.path ?? null,
          key: m.groups!.key,
          value: m.groups!.value,
        });
      }
    }
  }
  return found;
}

function depSlug(dep: string): string {
  let parts = dep
    .replace(/^https?:\/\//, "")
    .split("/")
    .filter((p) => p && !/^v\d+$/.test(p));
  if (parts.length && parts[0].includes(".")) parts = parts.slice(1);
  return sanitize(parts.slice(-2).join("-"));
}

function setValue(path: string, key: string, old: string, value: string): void {
  const pat = new RegExp(`(#\\s*update:[^\\n]*\\n\\s*${escapeRe(key)}\\s*=\\s*")${escapeRe(old)}"`);
  const text = readFileSync(path, "utf8");
  if (!pat.test(text)) throw new Error(`could not rewrite ${key} in ${path}`);
  writeFileSync(path, text.replace(pat, (_, head: string) => head + value + '"'));
}

function annotationGroups(repo: string, cfg: Toml): Group[] {
  if (cfg.enabled === false) return [];
  const byDep = new Map<string, Annotation[]>();
  for (const a of findAnnotations(repo, cfg.paths ?? ["packages"])) {
    const k = JSON.stringify([a.datasource, a.dep, a.branch]);
    byDep.set(k, [...(byDep.get(k) ?? []), a]);
  }
  const groups: Group[] = [];
  for (const anns of byDep.values()) {
    const { datasource: ds, dep, branch } = anns[0];
    if (!["github-releases", "go", "git-refs"].includes(ds)) {
      log(`warn: unsupported datasource ${ds} for ${dep}`);
      continue;
    }
    groups.push({
      name: (ds === "go" ? "go-" : "src-") + depSlug(dep),
      kind: "source",
      title: `${ds} ${dep}`,
      details: anns.map((a) => `${a.file}:${a.key}=${a.value}`),
      apply: async (wt) => {
        const current = anns[0].value;
        let next: string | null;
        if (ds === "github-releases") next = await latestGithubRelease(dep, current);
        else if (ds === "go") next = await latestGo(dep, current);
        else {
          next = latestGitRef(dep, branch ?? "main");
          if (next === current) next = null;
        }
        if (!next) return null;
        for (const a of anns) setValue(join(wt, a.file), a.key, a.value, next);
        const pkgs = [...new Set(anns.map((a) => stem(a.file)))].sort();
        // update-hash also refreshes siblings sharing the new rev
        run(["nix", "run", `${FLAKE}#update-hash`, "--", pkgs[0]], wt);
        // update-hash restores the hash on failure; a build is the real check
        const problem = await problemOf(() => pkgs.forEach((p) => nixBuild(wt, p)));
        const show = (v: string) => (ds === "git-refs" ? v.slice(0, 12) : v);
        const paths = [...new Set(anns.flatMap((a) => (a.path ? [a.path] : [])))].sort();
        return {
          problem,
          subject: `chore(deps): update ${dep} to ${show(next)}`,
          changes: [
            {
              name: dep.replace(/^https?:\/\/(github\.com\/)?/, ""),
              from: show(current),
              to: show(next),
              repo: ds === "github-releases" ? dep : repoOfUrl(dep),
              versioned: ds !== "git-refs",
              fromRef: current,
              toRef: next,
              paths: paths.length ? paths : undefined,
            },
          ],
        };
      },
    });
  }
  return groups;
}

// --- nix-update --------------------------------------------------------------

function packageName(path: string): string {
  const parts = path.split(sep);
  return parts.at(-1) === "package.nix" ? parts.at(-2)! : stem(path);
}

/** GitHub repository a package is fetched from, as far as its file says so literally. */
function sourceRepo(text: string): string | null {
  const owner = /\bowner\s*=\s*"([^"$]+)"/.exec(text)?.[1];
  const name = /\brepo\s*=\s*"([^"$]+)"/.exec(text)?.[1];
  return owner && name ? `${owner}/${name}` : repoOfUrl(text);
}

/** Packages annotated `# update: nix-update [extra args]` above their version. */
function nixUpdateGroups(repo: string, cfg: Toml): Group[] {
  if (cfg.enabled === false) return [];
  const groups: Group[] = [];
  for (const base of cfg.paths ?? ["packages"]) {
    for (const file of nixFiles(repo, base)) {
      const lines = readFileSync(join(repo, file), "utf8").split("\n");
      lines.forEach((line, i) => {
        if (!/^\s*version\s*=/.test(line)) return;
        for (const body of commentsAbove(lines, i)) {
          const words = shlexSplit(body);
          if (words[0] !== "nix-update") continue;
          const pkg = packageName(file);
          const extra = words.slice(1);
          groups.push({
            name: `pkg-${sanitize(pkg)}`,
            kind: "nix-update",
            title: `nix-update ${pkg}`,
            details: [`${file}: ${body}`],
            apply: async (wt) => {
              run(["nix-update", "--flake", ...extra, pkg], wt);
              if (!isDirty(wt)) return null;
              const problem = await problemOf(() => nixBuild(wt, pkg));
              const diff = git(wt, "diff", "-U0", "--", file);
              const from = /^-\s*version\s*=\s*"([^"]+)"/m.exec(diff)?.[1];
              const to = /^\+\s*version\s*=\s*"([^"]+)"/m.exec(diff)?.[1];
              return {
                problem,
                subject: `chore(deps): update ${pkg}` + (to ? ` to ${to}` : ""),
                changes: from && to ? [{ name: pkg, from, to, repo: sourceRepo(lines.join("\n")), versioned: true }] : [],
              };
            },
          });
        }
      });
    }
  }
  return groups;
}

// --- npm ---------------------------------------------------------------------

const NPM_DEPS = ["dependencies", "devDependencies"];

interface NpmInfo {
  versions: string | string[];
  time: Record<string, string>;
  "dist-tags": { latest: string };
  "repository.url"?: string;
}

/** Newest version that isn't above the `latest` tag and was published before the cutoff. */
function newestNpm(current: string, info: NpmInfo, before: Date, allowMajor: boolean): string | null {
  const latest = shape(info["dist-tags"].latest)?.nums;
  const versions = [info.versions].flat().filter((v) => {
    const nums = shape(v)?.nums;
    return nums && latest && cmpVersion(nums, latest) <= 0 && new Date(info.time[v]) <= before;
  });
  return newest(current, versions, allowMajor, null);
}

/**
 * Two groups per project: updates within a major version, and new majors, so
 * one that breaks the build doesn't hold up the others.
 */
function npmGroups(cfg: Toml): Group[] {
  if (cfg.enabled === false) return [];
  return Object.entries((cfg.projects ?? {}) as Record<string, string>).flatMap(([pkg, dir]) =>
    [false, true].map((major): Group => ({
      name: `npm-${sanitize(pkg)}${major ? "-major" : ""}`,
      kind: "npm",
      title: `npm ${pkg}${major ? " (majors)" : ""}`,
      details: [`${dir}/package.json`],
      apply: async (wt) => {
        const cwd = join(wt, dir);
        const manifest = join(cwd, "package.json");
        const text = readFileSync(manifest, "utf8");
        const json = JSON.parse(text);
        const lock = JSON.parse(readFileSync(join(cwd, "package-lock.json"), "utf8"));
        const before = new Date(Date.now() - (cfg.min_age_days ?? 0) * 86_400_000);
        const changes: Change[] = [];
        for (const section of NPM_DEPS) {
          for (const [dep, range] of Object.entries((json[section] ?? {}) as Record<string, string>)) {
            const from: string | undefined = lock.packages[`node_modules/${dep}`]?.version;
            const prefix = /^([~^]?)\d+\.\d+\.\d+$/.exec(range)?.[1];
            if (!from || prefix === undefined) {
              log(`    skip ${dep}: ${from ? `unsupported range ${range}` : "not in the lock file"}`);
              continue;
            }
            const info: NpmInfo = JSON.parse(
              run(["npm", "view", dep, "versions", "time", "dist-tags", "repository.url", "--json"], cwd),
            );
            const to = newestNpm(from, info, before, major);
            if (!to || (major && shape(to)!.nums[0] === shape(from)!.nums[0])) continue;
            json[section][dep] = prefix + to;
            changes.push({ name: dep, from, to, repo: repoOfUrl(info["repository.url"] ?? ""), versioned: true });
          }
        }
        if (!changes.length) return null;
        writeFileSync(manifest, JSON.stringify(json, null, 2) + "\n");
        const problem = await problemOf(() => {
          // also refreshes indirect dependencies; --before keeps young ones out
          run(["npm", "update", "--package-lock-only", "--ignore-scripts", "--no-audit", "--no-fund",
            `--before=${before.toISOString()}`], cwd);
          const nix = join(cwd, "package.nix");
          if (existsSync(nix)) {
            const hash = run(["prefetch-npm-deps", "package-lock.json"], cwd);
            writeFileSync(nix, readFileSync(nix, "utf8").replace(/(npmDepsHash = ")[^"]*"/, (_, head: string) => `${head}${hash}"`));
          }
          nixBuild(wt, pkg);
        });
        const [first] = changes;
        return {
          problem,
          subject: `chore(deps): update ${changes.length === 1 ? `${first.name} to ${first.to} in ${pkg}` : `npm packages of ${pkg}`}`,
          changes,
        };
      },
    })),
  );
}

// --- container images ----------------------------------------------------------

const IMAGE_RE = /(\bimage\s*=\s*")([^"$\s]+)(")/g;

interface ImageRef {
  file: string;
  repo: string;
  tag: string;
  digest: string | null;
  inline: Record<string, string>;
}

interface ImagePolicy {
  allowMajor: boolean;
  tagRegex: string | null;
  platforms: "keep" | string[];
}

function refOf(img: ImageRef): string {
  return `${img.repo}:${img.tag}` + (img.digest ? `@${img.digest}` : "");
}

function parseImage(s: string): [string, string, string | null] | null {
  if (s.includes("://") || s.startsWith("docker-archive:")) return null;
  const at = s.indexOf("@");
  const ref = at < 0 ? s : s.slice(0, at);
  const digest = at < 0 ? "" : s.slice(at + 1);
  const colon = ref.lastIndexOf(":");
  if (colon < 0) return null;
  const tag = ref.slice(colon + 1);
  if (tag.includes("/")) return null;
  return [ref.slice(0, colon), tag, digest || null];
}

function imageSlug(repo: string): string {
  let parts = repo.split("/");
  if (parts.length > 1 && (parts[0].includes(".") || parts[0].includes(":"))) parts = parts.slice(1);
  if (parts[0] === "library") parts = parts.slice(1);
  return "image-" + sanitize(parts.join("-"));
}

function findImages(repo: string, cfg: Toml): ImageRef[] {
  const excludes: string[] = cfg.exclude_paths ?? [];
  const found: ImageRef[] = [];
  for (const base of cfg.paths ?? ["modules"]) {
    for (const file of nixFiles(repo, base)) {
      if (excludes.some((e) => file === e || file.startsWith(e.replace(/\/$/, "") + "/"))) continue;
      const lines = readFileSync(join(repo, file), "utf8").split("\n");
      lines.forEach((line, i) => {
        for (const m of line.matchAll(IMAGE_RE)) {
          const p = parseImage(m[2]);
          if (!p) continue;
          const inline: Record<string, string> = {};
          for (const body of commentsAbove(lines, i)) Object.assign(inline, parseAttrs(body));
          found.push({ file, repo: p[0], tag: p[1], digest: p[2], inline });
        }
      });
    }
  }
  return found;
}

function truthy(v: string): boolean {
  if (["true", "yes", "1"].includes(v.toLowerCase())) return true;
  if (["false", "no", "0"].includes(v.toLowerCase())) return false;
  throw new Error(`not a boolean: ${v}`);
}

/**
 * The change of one image. Its labels name the source repository and commit;
 * `changelog=owner/repo` overrides a missing or misleading label.
 */
function imageChange(name: string, oldRef: string, newRef: string, override: string | undefined, registry: Registry): Change {
  const labels = (ref: string): Record<string, string> => {
    try {
      return registry.labels(ref);
    } catch (e) {
      log(`    warn: no labels for ${ref}: ${(e as Error).message}`);
      return {};
    }
  };
  const [before, after] = [labels(oldRef), labels(newRef)];
  const [, oldTag, oldDigest] = parseImage(oldRef)!;
  const [, newTag, newDigest] = parseImage(newRef)!;
  const show = (tag: string, digest: string | null) =>
    oldTag === newTag && digest ? `${tag}@${digest.slice(7, 19)}` : tag;
  const revision = "org.opencontainers.image.revision";
  return {
    name,
    from: show(oldTag, oldDigest),
    to: show(newTag, newDigest),
    repo: override ?? repoOfUrl(after["org.opencontainers.image.source"] ?? ""),
    versioned: oldTag !== newTag,
    fromRef: before[revision],
    toRef: after[revision],
  };
}

/** Global defaults from updates.toml, overridden by `# update:` above the image. */
function imagePolicy(cfg: Toml, img: ImageRef): ImagePolicy | null {
  const inline = img.inline;
  const unknown = Object.keys(inline).filter((k) => !["enabled", "allow_major", "tag_regex", "platforms", "changelog", "group"].includes(k));
  if (unknown.length) throw new Error(`${img.file}: unknown image update keys ${JSON.stringify(unknown.sort())}`);
  if ("enabled" in inline) {
    if (!truthy(inline.enabled)) return null;
  } else if (((cfg.disabled ?? []) as string[]).some((pat) => new RegExp(pat).test(img.repo))) {
    return null;
  }
  const policy: ImagePolicy = { allowMajor: cfg.allow_major ?? true, tagRegex: null, platforms: "keep" };
  if ("allow_major" in inline) policy.allowMajor = truthy(inline.allow_major);
  if ("tag_regex" in inline) {
    new RegExp(inline.tag_regex); // fail early on an invalid pattern
    policy.tagRegex = inline.tag_regex;
  }
  if ("platforms" in inline) policy.platforms = inline.platforms.split(",").filter(Boolean);
  return policy;
}

function imageGroups(repo: string, cfg: Toml, registry: Registry): Group[] {
  if (cfg.enabled === false) return [];
  const byName = new Map<string, ImageRef[]>();
  for (const img of findImages(repo, cfg)) {
    const key = img.inline.group ? `group ${img.inline.group}` : img.repo;
    byName.set(key, [...(byName.get(key) ?? []), img]);
  }
  const groups: Group[] = [];
  for (const name of [...byName.keys()].sort()) {
    const policies = new Map<ImageRef, ImagePolicy>();
    for (const r of byName.get(name)!) {
      const p = imagePolicy(cfg, r);
      if (p) policies.set(r, p);
    }
    const refs = [...policies.keys()];
    if (!refs.length) continue;
    const repos = [...new Set(refs.map((r) => r.repo))];
    // images of one project released together only move to tags they all have
    const lockstep = repos.length > 1 && new Set(refs.map((r) => r.tag)).size === 1;
    groups.push({
      name: refs[0].inline.group ? `image-${sanitize(refs[0].inline.group)}` : imageSlug(name),
      kind: "image",
      title: `image ${name}`,
      details: [
        ...new Set(
          refs.map((r) => `${r.file}: ${refOf(r)}` + (Object.keys(r.inline).length ? `  ${JSON.stringify(r.inline)}` : "")),
        ),
      ].sort(),
      apply: async (wt) => {
        const changes = new Map<string, string>();
        for (const r of refs) {
          const ref = refOf(r);
          if (changes.has(ref)) continue;
          const policy = policies.get(r)!;
          let tags = registry.tags(r.repo);
          if (lockstep) tags = tags.filter((t) => repos.every((other) => registry.tags(other).includes(t)));
          const newTag = newest(r.tag, tags, policy.allowMajor, policy.tagRegex);
          if (newTag === null && r.digest === null) continue;
          let newRef = `${r.repo}:${newTag ?? r.tag}`;
          if (r.digest !== null) {
            const digest = registry.digest(newRef);
            if (digest === r.digest) continue;
            newRef += `@${digest}`;
          }
          const oldPlatforms = registry.platforms(r.digest === null ? ref : `${r.repo}@${r.digest}`);
          const newPlatforms = registry.platforms(newRef);
          const required =
            policy.platforms === "keep"
              ? [...oldPlatforms].filter((p) => p.startsWith("linux/"))
              : policy.platforms;
          const missing = required.filter((p) => !newPlatforms.has(p)).sort();
          if (missing.length) {
            log(`skip ${newRef}: missing platforms ${JSON.stringify(missing)}`);
            if (lockstep) return null;
            continue;
          }
          changes.set(ref, newRef);
        }
        if (!changes.size) return null;
        for (const r of refs) {
          const next = changes.get(refOf(r));
          if (!next) continue;
          const p = join(wt, r.file);
          writeFileSync(p, readFileSync(p, "utf8").replaceAll(`"${refOf(r)}"`, `"${next}"`));
        }
        const [oldRef, newRef] = changes.entries().next().value!;
        const tagOf = (ref: string) => ref.split("@")[0].split(":").at(-1)!;
        const override = (ref: string) => {
          const repoName = parseImage(ref)![0];
          return refs.find((r) => r.repo === repoName && r.inline.changelog)?.inline.changelog;
        };
        const sameTag = new Set([...changes.values()].map(tagOf)).size === 1;
        return {
          subject: !sameTag
            ? `chore(deps): update image ${name}`
            : tagOf(oldRef) !== tagOf(newRef)
              ? `chore(deps): update image ${name} to ${tagOf(newRef)}`
              : `chore(deps): update image ${name}:${tagOf(newRef)} digest`,
          changes: [...changes]
            .map(([from, to]) => imageChange(parseImage(from)![0], from, to, override(from), registry))
            // images of one project share their release notes
            .map((c, i, all) => {
              const seen = all.slice(0, i).some((o) => c.repo && o.repo === c.repo && o.from === c.from && o.to === c.to);
              return seen ? { ...c, linkOnly: true } : c;
            }),
        };
      },
    });
  }
  return groups;
}

// --------------------------------------------------------------------------
// pull requests

function pullBody(
  branch: string,
  tree: string,
  version: string,
  base: string,
  details: string[],
  changelog: string,
  problem: string | null,
  fixes: string[],
): string {
  return [
    ...(problem
      ? [
          `### ${fixes.length ? "Broken without the fixes below" : "Needs fixes"}`,
          "",
          "The update alone fails with:",
          "",
          "~~~~text",
          problem.replaceAll("~~~~", "~ ~ ~ ~"),
          "~~~~",
          "",
        ]
      : []),
    ...(fixes.length ? ["### Fixes on this branch", "", ...fixes.map((f) => `- ${f}`), ""] : []),
    ...(details.length ? [...details.map((d) => `- \`${d}\``), ""] : []),
    ...(changelog ? [changelog, "", "---", ""] : []),
    `Generated by shinyflakes-update from \`${base.slice(0, 12)}\`. The update is regenerated on every run;`,
    "commits you add on top of it are kept.",
    "",
    markers(branch, tree, version),
  ].join("\n");
}

// --------------------------------------------------------------------------
// driver

function discover(repo: string, config: Toml, registry: Registry): Group[] {
  const groups = [
    ...tackGroups(repo, config.tack ?? {}),
    ...annotationGroups(repo, config.sources ?? {}),
    ...nixUpdateGroups(repo, config.sources ?? {}),
    ...npmGroups(config.npm ?? {}),
    ...imageGroups(repo, config.images ?? {}, registry),
  ];
  const seen = new Map<string, number>();
  for (const g of groups) {
    // keep branch names unique
    const n = seen.get(g.name) ?? 0;
    seen.set(g.name, n + 1);
    if (n) g.name = `${g.name}-${n}`;
  }
  return groups;
}

/** Toplevel derivations of the hosts in `checks` at a commit; nothing is built. */
function hostDrvs(repo: string, rev: string): Map<string, string> {
  resetTo(repo, rev);
  const names = (attr: string) =>
    JSON.parse(run(["nix", "eval", "--json", `${FLAKE}#${attr}`, "--apply", "builtins.attrNames"], repo)) as string[];
  const checks = `checks.${HYDRA_SYSTEM}`;
  const hosts = new Set(names("nixosConfigurations"));
  const drvs = new Map<string, string>();
  // one host per process, like uncachedDrvs
  for (const name of names(checks).filter((n) => hosts.has(n))) {
    drvs.set(name, run(["nix", "path-info", "--derivation", `${FLAKE}#${checks}.${name}`], repo));
  }
  return drvs;
}

/** The changelog of the commit checked out in repo. Never fails, so it can't hold up an update. */
async function changelog(repo: string, base: string, changes: Change[], diffHosts: boolean): Promise<string> {
  let packages = "";
  if (diffHosts) {
    const head = git(repo, "rev-parse", "HEAD");
    try {
      packages = packageChanges(hostDrvs(repo, base), hostDrvs(repo, head));
    } catch (e) {
      log(`    warn: no package changes: ${(e as Error).message}`);
    }
    resetTo(repo, head);
  }
  return renderChanges(changes, packages);
}

const USAGE = `usage: shinyflakes-update [options]

  --repo DIR       dedicated clone to work in; its checkout is reset for every group (default: .)
  --remote NAME    default: origin
  --config PATH    path inside the repo (default: updates.toml)
  --only GLOB      group name or glob (repeatable)
  --kind KIND      tack, source, nix-update, npm, image (repeatable)
  --list           list groups and exit
  --dry-run        apply and commit locally; never push or touch pull requests
  --no-prune       keep update branches that became empty
  --no-pulls       push branches but don't open, update or close pull requests
  --allow-dirty    run in a checkout with local changes (they are discarded!)
`;

function globToRegExp(glob: string): RegExp {
  return new RegExp(
    "^" +
      glob.replace(/[.+^${}()|\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\?/g, ".").replace(/\[!/g, "[^") +
      "$",
  );
}

async function main(): Promise<number> {
  const { values: args } = parseArgs({
    options: {
      repo: { type: "string", default: "." },
      remote: { type: "string", default: "origin" },
      config: { type: "string", default: "updates.toml" },
      only: { type: "string", multiple: true, default: [] },
      kind: { type: "string", multiple: true, default: [] },
      list: { type: "boolean", default: false },
      "dry-run": { type: "boolean", default: false },
      "no-prune": { type: "boolean", default: false },
      "no-pulls": { type: "boolean", default: false },
      "allow-dirty": { type: "boolean", default: false },
      help: { type: "boolean", short: "h", default: false },
    },
  });
  if (args.help) {
    process.stdout.write(USAGE);
    return 0;
  }
  const repo = resolve(args.repo);
  const remote = args.remote;
  const dryRun = args["dry-run"];

  if (isDirty(repo) && !args["allow-dirty"]) {
    log(`${repo} has local changes; use a dedicated clone (or --allow-dirty to discard them)`);
    return 2;
  }

  git(repo, "fetch", "--quiet", "--prune", remote);
  const bootstrap = parseToml(
    gitMaybe(repo, "show", `${remote}/HEAD:${args.config}`) || git(repo, "show", `${remote}/main:${args.config}`),
  );
  const baseBranch: string = bootstrap.bot?.base ?? "main";
  const prefix: string = bootstrap.bot?.branch_prefix ?? "update/";
  const base = git(repo, "rev-parse", `${remote}/${baseBranch}`);
  const config = parseToml(git(repo, "show", `${base}:${args.config}`));
  const bot: Toml = config.bot ?? bootstrap.bot ?? {};
  const email: string = bot.email ?? "bot@localhost";

  const registry = new Registry();
  if (args.list) git(repo, "checkout", "--quiet", "--force", "--detach", base);
  else resetTo(repo, base);
  let groups = discover(repo, config, registry);

  if (args.only.length) groups = groups.filter((g) => args.only.some((o) => globToRegExp(o).test(g.name)));
  if (args.kind.length) groups = groups.filter((g) => args.kind.includes(g.kind));

  if (args.list) {
    for (const g of groups) {
      console.log(`${prefix}${g.name}\t${g.kind}\t${g.title}`);
      for (const d of g.details) console.log(`    ${d}`);
    }
    return 0;
  }

  // Pull request failures are reported but never stop branch updates.
  const pullsCfg: Toml = config.pulls ?? {};
  let pulls: Pulls | null = null;
  const pullFailed: string[] = [];
  if (pullsCfg.enabled && !dryRun && !args["no-pulls"]) {
    try {
      pulls = new Pulls(pullsCfg.repo, baseBranch, pullsCfg.author, repo);
      pulls.load();
    } catch (e) {
      log(`pull requests disabled for this run: ${(e as Error).message}`);
      pullFailed.push("(listing)");
      pulls = null;
    }
  }
  const syncPull = async (branch: string, fn: (p: Pulls) => void | Promise<void>) => {
    if (!pulls) return;
    try {
      await fn(pulls);
    } catch (e) {
      log(`    pull request FAILED: ${(e as Error).message}`);
      pullFailed.push(branch);
    }
  };

  const heads = remoteBranches(repo, remote, prefix);
  const author = ["-c", `user.name=${bot.name ?? "ci-bot"}`, "-c", `user.email=${email}`];
  const failed: string[] = [];
  const pushed: string[] = [];
  const unchanged: string[] = [];
  const empty: string[] = [];
  const broken: string[] = [];
  for (const g of groups) {
    const branch = prefix + g.name;
    log(`==> ${branch}`);
    try {
      resetTo(repo, base);
      const update = await g.apply(repo);
      if (update === null || !isDirty(repo)) {
        log("    up to date");
        empty.push(branch);
        continue;
      }
      const { subject, changes, problem = null } = update;
      git(repo, "add", "--update");
      git(repo, ...author, "commit", "--quiet", "--no-verify", "-m", subject, "-m",
        `Generated by shinyflakes-update from ${base.slice(0, 12)}.`);
      const version = patchId(repo, "HEAD");
      const old = heads.get(branch);
      let fixes: string[] = [];
      if (old) {
        gitMaybe(repo, "fetch", "--quiet", remote, old);
        const picks = fixCommits(repo, base, old);
        for (const sha of picks) {
          try {
            git(repo, ...author, "cherry-pick", "--empty=drop", sha);
          } catch (e) {
            gitMaybe(repo, "cherry-pick", "--abort");
            throw new Error(
              `not pushed, fix ${sha.slice(0, 12)} no longer applies to "${subject}"; ` +
                `rebase it by hand or drop it from ${branch}:\n${(e as Error).message}`,
            );
          }
        }
        if (picks.length) {
          fixes = git(repo, "log", "--reverse", "--format=%s", `-${picks.length}`, `${base}..HEAD`)
            .split("\n")
            .filter((s) => s && s !== subject);
          log(`    kept ${fixes.length} fixes`);
        }
      }
      if (problem) broken.push(branch);
      const tree = git(repo, "rev-parse", "HEAD^{tree}");
      // the changelog moves the checkout
      const head = git(repo, "rev-parse", "HEAD");
      const body = async () =>
        pullBody(branch, tree, version, base, g.details, await changelog(repo, base, changes, g.diffHosts ?? false), problem, fixes);
      const labels: Label[] = [];
      if (changes.some(isMajor)) labels.push("major");
      if (problem && !fixes.length) labels.push("broken");
      const pull = { head, tree, version, title: subject, labels, makeBody: body };
      if (old) {
        if (gitMaybe(repo, "rev-parse", `${old}^{tree}`) === tree) {
          log(`    ${subject}: remote branch already has this tree`);
          unchanged.push(branch);
          await syncPull(branch, (p) => p.sync(branch, { ...pull, head: old }));
          continue;
        }
      }
      log(`    ${subject}`);
      if (dryRun) {
        log("    (dry run, not pushed)\n" + git(repo, "diff", "--stat", base, "HEAD"));
        console.log(`${await body()}\n`);
      } else {
        git(repo, "push", "--quiet", `--force-with-lease=refs/heads/${branch}:${old ?? ""}`, remote,
          `HEAD:refs/heads/${branch}`);
      }
      pushed.push(branch);
      await syncPull(branch, (p) => p.sync(branch, pull));
    } catch (e) {
      // keep going; one broken group must not block the rest
      log(`    FAILED: ${(e as Error).message}`);
      failed.push(branch);
    }
  }

  // A renamed or removed group leaves its branch behind; only a full run knows all groups.
  if (!args.only.length && !args.kind.length) {
    const known = new Set(groups.map((g) => prefix + g.name));
    empty.push(...[...heads.keys()].filter((b) => !known.has(b)));
  }

  // A group that ran cleanly and found nothing means its branch landed or is obsolete.
  for (const branch of empty) {
    const sha = heads.get(branch);
    if (!sha || args["no-prune"]) continue;
    gitMaybe(repo, "fetch", "--quiet", remote, sha);
    const fixes = fixCommits(repo, base, sha);
    if (fixes.length) {
      log(`keep ${branch}: ${fixes.length} fixes on it aren't on ${baseBranch}`);
      continue;
    }
    log(`prune ${branch}` + (dryRun ? " (dry run)" : ""));
    if (dryRun) continue;
    await syncPull(branch, (p) => p.close(branch));
    git(repo, "push", "--quiet", `--force-with-lease=refs/heads/${branch}:${sha}`, remote, `:refs/heads/${branch}`);
  }

  // Pull requests whose branch is gone, because closing them failed when it was pruned.
  if (!args["no-prune"]) {
    for (const branch of pulls?.openBranches() ?? []) {
      if (!heads.has(branch) && !pushed.includes(branch)) await syncPull(branch, (p) => p.close(branch));
    }
  }

  git(repo, "checkout", "--quiet", "--force", "--detach", base);
  log(`\n${dryRun ? "would push" : "pushed"} ${pushed.length}, unchanged ${unchanged.length}, ` +
    `up to date ${empty.length}, failed ${failed.length}, pull request failures ${pullFailed.length}`);
  for (const b of failed) log(`  failed: ${b}`);
  for (const b of broken) log(`  needs fixes: ${b}`);
  for (const b of pullFailed) log(`  pull request failed: ${b}`);
  return failed.length || pullFailed.length ? 1 : 0;
}

process.exitCode = await main();
