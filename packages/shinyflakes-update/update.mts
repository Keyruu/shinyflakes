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
import { readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { join, relative, resolve, sep } from "node:path";
import { parseArgs } from "node:util";

const FLAKE = ".?submodules=1";
const UPDATE_COMMENT_RE = /^\s*#\s*update:\s*(.*?)\s*$/;

type Toml = Record<string, any>;

function log(msg: string): void {
  process.stderr.write(msg + "\n");
}

function run(cmd: string[], cwd?: string, check = true, env?: NodeJS.ProcessEnv): string {
  const res = spawnSync(cmd[0], cmd.slice(1), {
    cwd,
    env: env ? { ...process.env, ...env } : process.env,
    encoding: "utf8",
    maxBuffer: 1 << 30,
  });
  if (res.error) throw new Error(`${cmd.join(" ")}: ${res.error.message}`);
  if (check && res.status !== 0) {
    const out = (res.stdout ?? "") + (res.stderr ?? "");
    throw new Error(`${cmd.join(" ")} failed (${res.status}):\n${out.slice(-3000)}`);
  }
  return (res.stdout ?? "").trim();
}

function git(repo: string, ...args: string[]): string {
  return run(["git", ...args], repo);
}

function gitMaybe(repo: string, ...args: string[]): string {
  return run(["git", ...args], repo, false);
}

/** Node has no TOML parser; the nix we already depend on does. */
function parseToml(text: string): Toml {
  return JSON.parse(
    run(["nix-instantiate", "--eval", "--strict", "--json", "--argstr", "s", text, "--expr", "{ s }: builtins.fromTOML s"]),
  );
}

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

type Version = number[];

function cmpVersion(a: Version, b: Version): number {
  for (let i = 0; i < Math.min(a.length, b.length); i++) {
    if (a[i] !== b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
}

/** Split a tag into (prefix, component count, suffix, numbers). */
function shape(tag: string): { key: string; nums: Version } | null {
  const m = VERSION_RE.exec(tag);
  if (!m) return null;
  const nums = m[2].split(".").map(Number);
  return { key: JSON.stringify([m[1], nums.length, m[3]]), nums };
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

async function httpGet(url: string, json: boolean): Promise<Response> {
  const headers: Record<string, string> = { "User-Agent": "shinyflakes-update" };
  if (json) headers.Accept = "application/json";
  const token = process.env.GITHUB_TOKEN;
  if (token && url.startsWith("https://api.github.com/")) headers.Authorization = `Bearer ${token}`;
  const res = await fetch(url, { headers, signal: AbortSignal.timeout(30_000) });
  if (!res.ok) throw new Error(`GET ${url}: ${res.status} ${res.statusText}`);
  return res;
}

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
}

// --------------------------------------------------------------------------
// groups

interface Group {
  name: string;
  kind: string;
  title: string;
  /** Returns the commit subject, or null if there is nothing to do. */
  apply: (wt: string) => Promise<string | null>;
  details: string[];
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
    if (res.status !== 0) throw new Error(`nix ${args.join(" ")} failed:\n${(res.stderr ?? "").slice(-3000)}`);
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

function tackGroups(repo: string, cfg: Toml): Group[] {
  if (cfg.enabled === false) return [];
  const pins = parseToml(readFileSync(join(repo, ".tack/pins.toml"), "utf8"));
  let names = Object.keys(pins.inputs ?? {});
  const wanted = cfg.groups ?? "all";
  if (wanted !== "all") names = names.filter((n) => wanted.includes(n));
  names = names.filter((n) => !(cfg.exclude ?? []).includes(n));
  const after: Toml = cfg.after ?? {};
  const hydra: Toml = cfg.hydra ?? {};
  return names.map((name) => ({
    name: `tack-${name}`,
    kind: "tack",
    title: `tack group ${name}`,
    details: [],
    apply: async (wt) => {
      run(["tack", "update", name], wt);
      if (!isDirty(wt)) return null;
      for (const cmd of (after[name]?.commands ?? []) as string[][]) run(cmd, wt);
      if ((hydra.groups ?? []).includes(name)) {
        const broken = await hydraFailures(wt, hydra.ignore ?? []);
        if (broken.length) throw new Error(`not pushed, these packages failed on Hydra: ${broken.join(", ")}`);
      }
      return `chore(deps): tack update ${name}`;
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
        for (const p of pkgs) nixBuild(wt, p);
        return `chore(deps): update ${dep} to ${ds === "git-refs" ? next.slice(0, 12) : next}`;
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
              run(["nix-update", "--flake", "--build", ...extra, pkg], wt);
              if (!isDirty(wt)) return null;
              const m = /^\+\s*version\s*=\s*"([^"]+)"/m.exec(git(wt, "diff", "-U0"));
              return `chore(deps): update ${pkg}` + (m ? ` to ${m[1]}` : "");
            },
          });
        }
      });
    }
  }
  return groups;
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

/** Global defaults from updates.toml, overridden by `# update:` above the image. */
function imagePolicy(cfg: Toml, img: ImageRef): ImagePolicy | null {
  const inline = img.inline;
  const unknown = Object.keys(inline).filter((k) => !["enabled", "allow_major", "tag_regex", "platforms"].includes(k));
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
  const byRepo = new Map<string, ImageRef[]>();
  for (const img of findImages(repo, cfg)) byRepo.set(img.repo, [...(byRepo.get(img.repo) ?? []), img]);
  const groups: Group[] = [];
  for (const name of [...byRepo.keys()].sort()) {
    const policies = new Map<ImageRef, ImagePolicy>();
    for (const r of byRepo.get(name)!) {
      const p = imagePolicy(cfg, r);
      if (p) policies.set(r, p);
    }
    const refs = [...policies.keys()];
    if (!refs.length) continue;
    groups.push({
      name: imageSlug(name),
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
          const newTag = newest(r.tag, registry.tags(name), policy.allowMajor, policy.tagRegex);
          if (newTag === null && r.digest === null) continue;
          let newRef = `${name}:${newTag ?? r.tag}`;
          if (r.digest !== null) {
            const digest = registry.digest(newRef);
            if (digest === r.digest) continue;
            newRef += `@${digest}`;
          }
          const oldPlatforms = registry.platforms(r.digest === null ? ref : `${name}@${r.digest}`);
          const newPlatforms = registry.platforms(newRef);
          const required =
            policy.platforms === "keep"
              ? [...oldPlatforms].filter((p) => p.startsWith("linux/"))
              : policy.platforms;
          const missing = required.filter((p) => !newPlatforms.has(p)).sort();
          if (missing.length) {
            log(`skip ${newRef}: missing platforms ${JSON.stringify(missing)}`);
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
        if (tagOf(oldRef) !== tagOf(newRef)) return `chore(deps): update image ${name} to ${tagOf(newRef)}`;
        return `chore(deps): update image ${name}:${tagOf(newRef)} digest`;
      },
    });
  }
  return groups;
}

// --------------------------------------------------------------------------
// pull requests

interface Pull {
  uri: string;
  state: string;
}

/**
 * Tangled pull requests through the `tangled` CLI, which must already be
 * logged in as the bot. The record doesn't name its source branch in the
 * listing, so the body carries it in a marker line; only the bot's own pull
 * requests count, so nobody else's body can steer it.
 */
class Pulls {
  private byBranch = new Map<string, Pull[]>();
  private readonly marker = /^shinyflakes-update branch: `([^`]+)`$/m;
  private readonly repo: string;
  private readonly target: string;
  private readonly author: string;
  private readonly cwd: string;

  constructor(repo: string, target: string, author: string, cwd: string) {
    if (!repo || !author) throw new Error("[pulls] needs repo and author in updates.toml");
    this.repo = repo;
    this.target = target;
    this.author = author;
    this.cwd = cwd;
  }

  private tangled(...args: string[]): string {
    return run(["tangled", ...args, "--repo", this.repo], this.cwd, true, { TANGLED_INTERACTIVE: "never" });
  }

  load(): void {
    const all = JSON.parse(this.tangled("pull", "list", "--state", "all", "--limit", "1000", "--template", "json") || "[]") as {
      uri: string;
      state: string;
      author?: { did?: string; handle?: string };
      value?: { body?: string };
    }[];
    for (const p of all) {
      if (p.author?.handle !== this.author && p.author?.did !== this.author) continue;
      const m = this.marker.exec(p.value?.body ?? "");
      if (!m) continue;
      this.byBranch.set(m[1], [...(this.byBranch.get(m[1]) ?? []), { uri: p.uri, state: p.state }]);
    }
  }

  private open(branch: string): Pull | undefined {
    return this.byBranch.get(branch)?.find((p) => p.state === "open");
  }

  body(branch: string, base: string, details: string[]): string {
    const lines = details.length ? [...details.map((d) => `- \`${d}\``), ""] : [];
    return [
      ...lines,
      `Generated by shinyflakes-update from \`${base.slice(0, 12)}\`. The branch is regenerated on every run;`,
      "put fixes on `main` or a branch of your own.",
      "",
      `shinyflakes-update branch: \`${branch}\``,
    ].join("\n");
  }

  /**
   * After a push: a new version of the open pull request, or a new one. An
   * unchanged branch only gets one if it never had any, so a pull request
   * closed by hand stays closed until the update moves on.
   */
  sync(branch: string, pushed: boolean, title: string, body: string): void {
    const open = this.open(branch);
    if (open) {
      if (!pushed) return;
      log(`    resubmit ${open.uri}`);
      this.tangled("pull", "resubmit", open.uri, "--source-branch", branch);
      this.tangled("pull", "edit", open.uri, `--title=${title}`, `--body=${body}`);
      return;
    }
    if (!pushed && this.byBranch.has(branch)) return;
    log("    open pull request");
    const out = this.tangled("pull", "create", "--from", branch, "--to", this.target, `--title=${title}`, `--body=${body}`);
    if (out) log(`    ${out.split("\n").at(-1)}`);
  }

  close(branch: string): void {
    const open = this.open(branch);
    if (!open) return;
    log(`    close ${open.uri}`);
    this.tangled("pull", "close", open.uri);
  }
}

// --------------------------------------------------------------------------
// driver

function discover(repo: string, config: Toml, registry: Registry): Group[] {
  const groups = [
    ...tackGroups(repo, config.tack ?? {}),
    ...annotationGroups(repo, config.sources ?? {}),
    ...nixUpdateGroups(repo, config.sources ?? {}),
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

function remoteBranches(repo: string, remote: string, prefix: string): Map<string, string> {
  const heads = new Map<string, string>();
  for (const line of git(repo, "ls-remote", "--heads", remote, `refs/heads/${prefix}*`).split("\n")) {
    if (!line) continue;
    const [sha, ref] = line.split("\t");
    heads.set(ref.replace(/^refs\/heads\//, ""), sha);
  }
  return heads;
}

function resetTo(repo: string, base: string): void {
  git(repo, "checkout", "--quiet", "--force", "--detach", base);
  git(repo, "clean", "-ffdq");
  // .gitmodules URLs are relative to the remote and may change between bases
  git(repo, "submodule", "sync", "--recursive", "--quiet");
  git(repo, "submodule", "update", "--init", "--recursive", "--quiet");
}

const USAGE = `usage: shinyflakes-update [options]

  --repo DIR       dedicated clone to work in; its checkout is reset for every group (default: .)
  --remote NAME    default: origin
  --config PATH    path inside the repo (default: updates.toml)
  --only GLOB      group name or glob (repeatable)
  --kind KIND      tack, source, nix-update, image (repeatable)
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
  const syncPull = (branch: string, fn: (p: Pulls) => void) => {
    if (!pulls) return;
    try {
      fn(pulls);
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
  for (const g of groups) {
    const branch = prefix + g.name;
    log(`==> ${branch}`);
    try {
      resetTo(repo, base);
      const subject = await g.apply(repo);
      if (subject === null || !isDirty(repo)) {
        log("    up to date");
        empty.push(branch);
        continue;
      }
      git(repo, "add", "--update");
      git(repo, ...author, "commit", "--quiet", "--no-verify", "-m", subject, "-m",
        `Generated by shinyflakes-update from ${base.slice(0, 12)}.`);
      const tree = git(repo, "rev-parse", "HEAD^{tree}");
      const old = heads.get(branch);
      const body = () => pulls!.body(branch, base, g.details);
      if (old) {
        gitMaybe(repo, "fetch", "--quiet", remote, old);
        if (gitMaybe(repo, "rev-parse", `${old}^{tree}`) === tree) {
          log(`    ${subject}: remote branch already has this tree`);
          unchanged.push(branch);
          syncPull(branch, (p) => p.sync(branch, false, subject, body()));
          continue;
        }
      }
      log(`    ${subject}`);
      if (dryRun) {
        log("    (dry run, not pushed)\n" + git(repo, "show", "--stat", "--format=", "HEAD"));
      } else {
        git(repo, "push", "--quiet", `--force-with-lease=refs/heads/${branch}:${old ?? ""}`, remote,
          `HEAD:refs/heads/${branch}`);
      }
      pushed.push(branch);
      syncPull(branch, (p) => p.sync(branch, true, subject, body()));
    } catch (e) {
      // keep going; one broken group must not block the rest
      log(`    FAILED: ${(e as Error).message}`);
      failed.push(branch);
    }
  }

  // A group that ran cleanly and found nothing means its branch landed or is obsolete.
  for (const branch of empty) {
    const sha = heads.get(branch);
    if (!sha || args["no-prune"]) continue;
    gitMaybe(repo, "fetch", "--quiet", remote, sha);
    const last = gitMaybe(repo, "log", "-1", "--format=%ae", sha);
    if (last !== email) {
      log(`keep ${branch}: last commit is by ${last || "unknown"}, not the bot`);
      continue;
    }
    log(`prune ${branch}` + (dryRun ? " (dry run)" : ""));
    if (dryRun) continue;
    syncPull(branch, (p) => p.close(branch));
    git(repo, "push", "--quiet", `--force-with-lease=refs/heads/${branch}:${sha}`, remote, `:refs/heads/${branch}`);
  }

  git(repo, "checkout", "--quiet", "--force", "--detach", base);
  log(`\n${dryRun ? "would push" : "pushed"} ${pushed.length}, unchanged ${unchanged.length}, ` +
    `up to date ${empty.length}, failed ${failed.length}, pull request failures ${pullFailed.length}`);
  for (const b of failed) log(`  failed: ${b}`);
  for (const b of pullFailed) log(`  pull request failed: ${b}`);
  return failed.length || pullFailed.length ? 1 : 0;
}

process.exitCode = await main();
