/**
 * Packages the hosts need that nixpkgs itself fails to build, and the nixpkgs
 * pull requests that repair them.
 *
 * Commits carry both as trailers: the update names what failed on Hydra, and a
 * patch commit names the pull request, so it can be applied again after the
 * update was regenerated.
 */

import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { FLAKE, git, httpGet, log, outputTail, run } from "./lib.mts";

const BROKEN = "Broken-On-Hydra";
const PATCH = "Nixpkgs-Patch";

export const HYDRA_SYSTEM = "x86_64-linux";

export interface HydraFailure {
  /** File name of the derivation, which names its log. */
  drv: string;
  name: string;
}

interface UncachedDrv extends HydraFailure {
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
export async function hydraFailures(repo: string, ignore: string[]): Promise<HydraFailure[]> {
  const ignored = ignore.map((re) => new RegExp(re));
  const queue = uncachedDrvs(repo).filter((d) => !ignored.some((re) => re.test(d.name)));
  const total = queue.length;
  const failed = new Map<string, HydraFailure>();
  const unknown: string[] = [];
  const worker = async () => {
    for (let d = queue.pop(); d; d = queue.pop()) {
      try {
        if (!(await urlExists(`https://hydra.nixos.org/log/${d.drv}`))) continue;
        const cached = await Promise.all(d.outputs.map((h) => urlExists(`https://cache.nixos.org/${h}.narinfo`)));
        if (cached.includes(false)) failed.set(d.name, { drv: d.drv, name: d.name });
      } catch (e) {
        unknown.push(`${d.name} (${e instanceof Error ? e.message : e})`);
      }
    }
  };
  await Promise.all(Array.from({ length: 3 }, worker));
  log(`    Hydra: checked ${total} uncached packages, ${failed.size} failed there`);
  if (unknown.length) log(`    warn: no answer for ${unknown.length} packages, e.g. ${unknown[0]}`);
  return [...failed.values()].sort((a, b) => (a.name < b.name ? -1 : 1));
}

export const brokenTrailers = (failures: HydraFailure[]) => failures.map((f) => `${BROKEN}: ${f.drv}`).join("\n");

const trailers = (repo: string, sha: string, key: string) =>
  [...git(repo, "log", "-1", "--format=%B", sha).matchAll(new RegExp(`^${key}: (.+)$`, "gm"))].map((m) => m[1]);

/** What failed on Hydra for an update commit. */
export function brokenIn(repo: string, sha: string): HydraFailure[] {
  return trailers(repo, sha, BROKEN).map((drv) => ({ drv, name: drv.slice(33, -".drv".length) }));
}

/** The build log, if Hydra still has it. */
export async function hydraLog(failure: HydraFailure): Promise<string> {
  try {
    return (await (await httpGet(`https://hydra.nixos.org/log/${failure.drv}`, false)).text()).replace(/\x1b\[[0-9;]*m/g, "");
  } catch (e) {
    return `(no log: ${(e as Error).message})`;
  }
}

// --------------------------------------------------------------------------
// patches

/** Pins that are a nixpkgs channel. */
export const NIXPKGS_PINS = ["nixpkgs", "nixpkgs-small", "nixpkgs-stable"];

export interface NixpkgsPatch {
  pin: string;
  pull: number;
  /** The head commit that was checked. */
  head: string;
}

export function patchIn(repo: string, sha: string): NixpkgsPatch | null {
  const m = /^(\S+) #(\d+) ([0-9a-f]{40})$/.exec(trailers(repo, sha, PATCH)[0] ?? "");
  return m && { pin: m[1], pull: Number(m[2]), head: m[3] };
}

/** Commits the patch on top of the checkout. Throws if it doesn't apply or isn't what was checked. */
export function commitPatch(repo: string, { pin, pull, head }: NixpkgsPatch, author: string[]): void {
  const token = process.env.GITHUB_TOKEN;
  run(["tack", "patch", "add", pin, `https://github.com/NixOS/nixpkgs/pull/${pull}`], repo, true, token ? { GH_TOKEN: token } : undefined);
  const lock = JSON.parse(readFileSync(join(repo, ".tack/pins.lock.json"), "utf8"));
  const patches = (lock[pin]?.patched?.patches ?? []) as { source: string; head?: string }[];
  const got = patches.find((p) => p.source.endsWith(`/NixOS/nixpkgs/pull/${pull}`))?.head;
  if (got !== head) throw new Error(`#${pull} is at ${got ?? "an unknown commit"} now, ${head} was checked`);
  git(repo, "add", "--all", ".tack");
  git(repo, ...author, "commit", "--quiet", "--no-verify", "-m", `fix(deps): patch ${pin} with NixOS/nixpkgs#${pull}`, "-m",
    `${PATCH}: ${pin} #${pull} ${head}`);
}

const TRUSTED = ["OWNER", "MEMBER", "COLLABORATOR"];
const API = "https://api.github.com";

/**
 * Anyone can open a pull request, and what it contains ends up on the hosts. So
 * it has to be merged, or a nixpkgs member wrote it or approved its last commit.
 */
export async function checkedPatch(pin: string, pull: number): Promise<NixpkgsPatch> {
  if (!NIXPKGS_PINS.includes(pin)) throw new Error(`${pin} isn't one of ${NIXPKGS_PINS.join(", ")}`);
  if (!Number.isSafeInteger(pull) || pull <= 0) throw new Error(`${pull} isn't a pull request number`);
  const url = `${API}/repos/NixOS/nixpkgs/pulls/${pull}`;
  const pr = (await (await httpGet(url, true)).json()) as {
    state: string; merged: boolean; draft?: boolean; author_association: string; head: { sha: string };
  };
  const patch = { pin, pull, head: pr.head.sha };
  if (pr.merged) return patch;
  if (pr.state !== "open" || pr.draft) throw new Error(`#${pull} is ${pr.draft ? "a draft" : "closed without being merged"}`);
  if (TRUSTED.includes(pr.author_association)) return patch;
  const reviews = (await (await httpGet(`${url}/reviews?per_page=100`, true)).json()) as {
    state: string; author_association: string; commit_id: string;
  }[];
  if (reviews.some((r) => r.state === "APPROVED" && r.commit_id === patch.head && TRUSTED.includes(r.author_association))) return patch;
  throw new Error(`#${pull} isn't merged, and no nixpkgs member wrote it or approved its last commit. Name it in the summary instead`);
}

export interface Candidate {
  number: number;
  title: string;
  state: "open" | "merged";
}

/** Recent pull requests that name a broken package. */
export async function candidates(failures: HydraFailure[]): Promise<Candidate[]> {
  const since = new Date(Date.now() - 45 * 86_400_000).toISOString().slice(0, 10);
  const found = new Map<number, Candidate>();
  for (const pname of new Set(failures.map((f) => f.name.replace(/-\d.*$/, "")))) {
    const q = `repo:NixOS/nixpkgs is:pr in:title "${pname}" updated:>=${since}`;
    try {
      const res = await httpGet(`${API}/search/issues?q=${encodeURIComponent(q)}&sort=updated&per_page=20`, true);
      for (const i of ((await res.json()) as { items: any[] }).items) {
        const merged = Boolean(i.pull_request?.merged_at);
        if (merged || i.state === "open") found.set(i.number, { number: i.number, title: i.title, state: merged ? "merged" : "open" });
      }
    } catch (e) {
      log(`    warn: no pull requests for ${pname}: ${(e as Error).message}`);
    }
  }
  return [...found.values()];
}
