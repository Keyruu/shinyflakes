/**
 * Reviews update branches with a coding agent, separately from the updater.
 *
 * This runner holds the credentials: it picks branches that need attention,
 * evaluates them, and pushes. The agent (pi) runs in a bubblewrap jail that
 * only has a copy of the public repository, without a shell. See
 * docs/updates.md.
 */

import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import { parseArgs } from "node:util";
import {
  fixCommits,
  FLAKE,
  git,
  httpGet,
  log,
  outputTail,
  parseToml,
  patchId,
  remoteBranches,
  resetTo,
  run,
  type Toml,
  TRANSIENT_RE,
  UPDATE_MARKER_RE,
  updateCommit,
} from "./lib.mts";
import { brokenIn, type Candidate, candidates, checkedPatch, commitPatch, type HydraFailure, hydraFailures, hydraLog, patchIn } from "./hydra.mts";
import { Pulls } from "./pulls.mts";

const SYSTEM = "x86_64-linux";
const ROUNDS = 3;
const ROUND_TIMEOUT = 40 * 60_000;

/** The only paths the agent may change, minus the machinery that checks or deploys its work. */
const EDITABLE = ["modules/", "packages/", "docs/"];
const PROTECTED = [
  "modules/aspects/private",
  "modules/aspects/agents",
  "modules/aspects/services/nixbot/",
  "modules/aspects/services/tangled/",
  "modules/aspects/services/shinyflakes-update",
  "packages/shinyflakes-update",
  "packages/publish-nixos-release",
];

interface Report {
  verdict: "no_change" | "fixed" | "needs_human" | "wait_upstream";
  commit_subject: string;
  summary: string;
  before_merge: string[];
  after_merge: string[];
  /** nixpkgs pull requests to apply. */
  nixpkgs_patches?: { pin: string; pull: number }[];
}

interface BranchState {
  /** Patch id of the update; a new version starts over. */
  key: string;
  reviewed: boolean;
  attempts: number;
  /** Someone has to act before merging; until then CI may fail, e.g. for want of a secret. */
  waiting?: boolean;
  /** Commits whose evaluation and CI result were handled. */
  checked?: string;
  ci?: string;
  /** nixpkgs pull requests the agent has seen, as `number:state`; a new one is worth another look. */
  candidates?: string[];
}

// --------------------------------------------------------------------------
// checks

interface Nix {
  ok: boolean;
  out: string;
  err: string;
}

function nix(repo: string, ...args: string[]): Nix {
  return evaluator("nix", repo, args);
}

function evaluator(command: string, repo: string, args: string[]): Nix {
  const res = spawnSync(command, args, { cwd: repo, encoding: "utf8", maxBuffer: 1 << 30 });
  const err = res.stderr ?? "";
  if (res.error) throw res.error;
  if (res.status !== 0 && (res.status === null || TRANSIENT_RE.test(outputTail(err)))) {
    throw new Error(`${basename(command)} ${args.join(" ")} failed (${res.status}):\n${outputTail(err)}`);
  }
  return { ok: res.status === 0, out: res.stdout.trim(), err };
}

const NOISE_RE = /untrusted flake configuration|SQLite database|is dirty|--accept-flake-config|not a trusted user/;

/** Evaluation warnings with their continuation lines. */
export function warningsIn(stderr: string): string[] {
  const found: string[] = [];
  let open = false;
  for (const line of stderr.replace(/\x1b\[[0-9;]*m/g, "").split("\n")) {
    if (/^(evaluation )?warning: |^trace: (evaluation )?warning: /.test(line)) {
      open = !NOISE_RE.test(line);
      if (open) found.push(line);
    } else if (open && /^\s+\S/.test(line)) found[found.length - 1] += `\n${line}`;
    else open = false;
  }
  return found;
}

function hostNames(repo: string): string[] {
  const res = nix(repo, "eval", "--json", `${FLAKE}#checks.${SYSTEM}`, "--apply", "builtins.attrNames");
  if (!res.ok) throw new Error(outputTail(res.err));
  return JSON.parse(res.out) as string[];
}

/** Evaluates every check of a commit; the errors and warnings, each with the hosts it affects. */
function evaluate(repo: string, rev: string): Map<string, string[]> {
  resetTo(repo, rev);
  const found = new Map<string, string[]>();
  const add = (text: string, name: string) => found.set(text, [...(found.get(text) ?? []), name]);
  let names: string[];
  try {
    names = hostNames(repo);
  } catch (e) {
    if (TRANSIENT_RE.test((e as Error).message)) throw e;
    return new Map([[(e as Error).message, ["the flake"]]]);
  }
  // one host per process: evaluating all of them at once needs too much memory
  for (const name of names) {
    // iets is several times faster; a cached result wouldn't repeat its warnings
    const iets = process.env.AGENT_IETS;
    if (!iets) throw new Error("AGENT_IETS isn't set");
    const res = evaluator(iets, repo, ["eval", "--no-tracing-cache", "--raw", `${FLAKE}#checks.${SYSTEM}.${name}.drvPath`]);
    if (!res.ok) add(outputTail(res.err), name);
    for (const w of new Set(warningsIn(res.err))) add(w, name);
  }
  return found;
}

/** Errors and warnings of the base commits evaluated in this run. */
const baseline = new Map<string, Set<string>>();

/** What a commit breaks: errors and warnings base doesn't have, and changed packages that don't build. */
function problemsOf(repo: string, base: string, rev: string): string[] {
  const found = evaluate(repo, rev);
  if (found.size) {
    if (!baseline.has(base)) baseline.set(base, new Set(evaluate(repo, base).keys()));
    for (const text of baseline.get(base)!) found.delete(text);
  }
  const problems = [...found].map(([text, hosts]) => `Evaluating ${hosts.join(", ")}:\n${text}`);
  resetTo(repo, rev);
  const packages = git(repo, "diff", "--name-only", "--diff-filter=d", base, rev, "--", "packages")
    .split("\n")
    .map((f) => /^packages\/([^/_][^/]*?)(?:\.nix|\/package\.nix)$/.exec(f)?.[1])
    .filter((p): p is string => p !== undefined);
  for (const pkg of new Set(packages)) {
    const res = nix(repo, "build", "--no-link", "--print-build-logs", `${FLAKE}#${pkg}`);
    if (!res.ok) problems.push(`Building package ${pkg}:\n${outputTail(res.err)}`);
  }
  return problems;
}

/** Interruptions and network trouble; database warnings are in every log and say nothing. */
const CI_TRANSIENT_RE = /interrupted by the user|unable to download|name resolution|no space left|out of memory/i;

/** Nix stopped a build that was silent for too long: the machine was overloaded, not the code broken. */
const CI_TIMEOUT_RE = /timed out after \d+ seconds/;

/** sops-nix checks at build time that secrets.yaml has every declared secret; only a person can add one. */
const MISSING_SECRET_RE = /secret \S+ in \S+ is not valid: the key '[^']+' cannot be found/;

/** Whether a CI log shows something the agent could repair. */
export function repairable(text: string): boolean {
  return !CI_TRANSIENT_RE.test(text) && !CI_TIMEOUT_RE.test(text) && !MISSING_SECRET_RE.test(text);
}

/** nixbot's result of a commit: null while there is none, otherwise the failures worth fixing. */
async function ciFailures(api: string, sha: string): Promise<string[] | null> {
  const json = async (path: string) => (await httpGet(`${api}/builds${path}`, true)).json() as Promise<any>;
  const build = (await json(`?commit=${sha}`)).items?.[0];
  if (!build || !["succeeded", "failed"].includes(build.status)) return null;
  if (build.status === "succeeded") return [];
  const res = await json(`/${build.number}/failures?tail=5000`);
  const failures = ((res.failures ?? []) as { attr: string; error?: string; log_tail?: string }[])
    // hundreds of "Cannot build" lines can follow a timeout, so that is looked for further up
    .filter((f) => !CI_TIMEOUT_RE.test(f.log_tail ?? ""))
    .map((f) => ({ attr: f.attr, text: `${f.error ?? ""}\n${(f.log_tail ?? "").split("\n").slice(-80).join("\n")}` }))
    .filter((f) => repairable(f.text))
    .map((f) => `CI build of ${f.attr}:\n${outputTail(f.text)}`);
  if (res.error && repairable(res.error)) failures.unshift(`CI:\n${outputTail(res.error)}`);
  return failures;
}

/** What the agent gets to know about packages nixpkgs fails to build. */
async function upstreamProblem(failures: HydraFailure[], pulls: Candidate[], context: string): Promise<string> {
  const logs = await Promise.all(
    failures.map(async (f) => {
      const file = `hydra-${f.name}.log`;
      if (!existsSync(join(context, file))) writeFileSync(join(context, file), await hydraLog(f));
      return `Hydra log of ${f.name}: /context/${file}`;
    }),
  );
  return [
    `UPSTREAM: with this nixpkgs these packages fail to build on Hydra: ${failures.map((f) => f.name).join(", ")}.`,
    "Our configuration didn't cause this. Look for a nixpkgs pull request that fixes it.",
    pulls.length ? "Recent pull requests that name them:" : "No recent pull request names them.",
    ...pulls.map((p) => `- #${p.number} (${p.state}) ${p.title}`),
    "",
    ...logs,
  ].join("\n");
}

/** The tip with the reported patches on it, and why some were refused. */
async function applyPatches(repo: string, tip: string, report: Report, author: string[]): Promise<{ head: string; refused: string[] }> {
  const refused: string[] = [];
  let head = tip;
  for (const { pin, pull } of report.nixpkgs_patches ?? []) {
    resetTo(repo, head);
    try {
      commitPatch(repo, await checkedPatch(pin, pull), author);
      head = git(repo, "rev-parse", "HEAD");
    } catch (e) {
      const message = (e as Error).message;
      if (TRANSIENT_RE.test(message)) throw e;
      refused.push(`Patching ${pin} with #${pull} failed:\n${message}`);
    }
  }
  resetTo(repo, head);
  return { head, refused };
}

// --------------------------------------------------------------------------
// the agent

/** The tree of the agent's workspace, or an error for the agent if it touched something it may not. */
export function workspaceTree(repo: string, work: string, tip: string, scratch: string): { tree: string; refused: string[] } {
  const env = { GIT_INDEX_FILE: join(scratch, "index") };
  const wt = ["git", `--git-dir=${git(repo, "rev-parse", "--absolute-git-dir")}`, `--work-tree=${work}`];
  run([...wt, "read-tree", tip], work, true, env);
  run([...wt, "add", "--all", "."], work, true, env);
  const tree = run([...wt, "write-tree"], work, true, env);
  const refused: string[] = [];
  for (const line of git(repo, "diff-tree", "-r", "--no-renames", tip, tree).split("\n").filter(Boolean)) {
    const [meta, path] = line.split("\t");
    const mode = meta.split(" ")[1];
    const ok =
      EDITABLE.some((p) => path.startsWith(p)) &&
      !PROTECTED.some((p) => path.startsWith(p)) &&
      !path.split("/").some((part) => part.startsWith(".")) &&
      ["100644", "100755", "000000"].includes(mode);
    if (!ok) refused.push(path);
  }
  return { tree, refused };
}

/** Tokens and price of all rounds, from pi's session file. */
export function usageOf(session: string): string {
  const sum = { calls: 0, input: 0, cacheRead: 0, output: 0, cost: 0 };
  for (const file of readdirSync(session, { recursive: true, encoding: "utf8" }).filter((f) => f.endsWith(".jsonl"))) {
    for (const line of readFileSync(join(session, file), "utf8").split("\n").filter(Boolean)) {
      const usage = JSON.parse(line).message?.usage;
      if (!usage) continue;
      sum.calls++;
      sum.input += usage.input + (usage.cacheWrite ?? 0);
      sum.cacheRead += usage.cacheRead;
      sum.output += usage.output;
      sum.cost += usage.cost?.total ?? 0;
    }
  }
  return `${sum.calls} model calls, ${sum.input} new + ${sum.cacheRead} cached input tokens, ${sum.output} output tokens, $${sum.cost.toFixed(3)}`;
}

/** The model isn't available: bad key, used up quota, or an outage. */
const OUTAGE_RE = /the agent didn't report[^]*(\b(401|402|403|429|5\d\d)\b|quota|rate.?limit|usage limit|overloaded|No API key)/i;

interface Jail {
  work: string;
  context: string;
  session: string;
  nixpkgs: [string, string] | null;
}

export function runAgent(jail: Jail, cfg: Toml, prompt: string): Report {
  const pi = process.env.AGENT_PI;
  const closure = process.env.AGENT_CLOSURE;
  const ca = process.env.AGENT_CA_BUNDLE;
  const key = process.env.OPENCODE_API_KEY;
  if (!pi || !closure || !ca) throw new Error("run this through the shinyflakes-update-agent package");
  if (!key) throw new Error("OPENCODE_API_KEY isn't set");
  const report = join(jail.session, "report.json");
  rmSync(report, { force: true });
  const ro = (from: string, to = from) => ["--ro-bind", from, to];
  const args = [
    "--unshare-all", "--share-net", "--die-with-parent", "--new-session", "--clearenv",
    // the keys come through stdin, so they aren't in the process list; after clearenv, which would drop them
    "--args", "0",
    "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp",
    ...readFileSync(closure, "utf8").split("\n").filter(Boolean).flatMap((p) => ro(p)),
    ...ro("/etc/resolv.conf"),
    ...ro("/etc/hosts"),
    ...ro(jail.context, "/context"),
    ...(jail.nixpkgs ? [...ro(jail.nixpkgs[0], "/nixpkgs-old"), ...ro(jail.nixpkgs[1], "/nixpkgs-new")] : []),
    "--bind", jail.work, "/work",
    "--bind", jail.session, "/session",
    "--chdir", "/work",
    "--setenv", "HOME", "/tmp",
    "--setenv", "SSL_CERT_FILE", ca,
    pi, "--print", "--offline",
    "--agent-dir", "/tmp/pi", "--session-dir", "/session", "--session-id", "update",
    "--model", cfg.model, "--thinking", cfg.thinking ?? "high",
    "--no-extensions", "--extension", join(import.meta.dirname, "agent-tools.ts"),
    "--no-mcp", "--no-skills", "--no-prompt-templates", "--no-themes", "--no-context-files", "--no-approve",
    "--tools", "read,grep,find,ls,edit,write,fetch_url,report",
    "--append-system-prompt", "/context/instructions.md",
    prompt,
  ];
  const res = spawnSync("bwrap", args, {
    encoding: "utf8",
    maxBuffer: 1 << 28,
    timeout: ROUND_TIMEOUT,
    killSignal: "SIGKILL",
    input: [["OPENCODE_API_KEY", key], ["GITHUB_TOKEN", process.env.GITHUB_TOKEN]]
      .filter(([, value]) => value)
      .map(([name, value]) => `--setenv\0${name}\0${value}\0`)
      .join(""),
  });
  if (!existsSync(report)) {
    throw new Error(`the agent didn't report (${res.status ?? res.signal}):\n${outputTail((res.stdout ?? "") + (res.stderr ?? ""))}`);
  }
  return parseReport(readFileSync(report, "utf8"));
}

// --------------------------------------------------------------------------
// one branch

const INFO = (repo: string, format: string, sha: string) => git(repo, "log", "-1", `--format=${format}`, sha);

/** New versions have release notes to check; pin groups, digests and revisions only matter if they break something. */
export function isVersionBump(group: string, subject: string): boolean {
  return !group.startsWith("tack-") && !/ digest$| to [0-9a-f]{12}$/.test(subject);
}

export function parseReport(json: string): Report {
  const report: Report = JSON.parse(json);
  // merging deploys, so whatever comes first has to be in the headline
  if (report.before_merge.length) report.verdict = "needs_human";
  // some models escape their line breaks twice
  if (!report.summary.includes("\n")) report.summary = report.summary.replaceAll("\\n", "\n");
  return report;
}

/** What a person sees first. Without edits, what still fails is what they are asked to solve. */
export function labelOf(report: Report, files: string[], problems: string[]): "broken" | "needs-you" | "reviewed" | "upstream" {
  if (report.verdict === "wait_upstream" && !problems.length) return "upstream";
  if (report.verdict === "needs_human" && (!problems.length || !files.length)) return "needs-you";
  return problems.length ? "broken" : "reviewed";
}

export function renderReport(report: Report, model: string, files: string[], problems: string[], sha: string | null): string {
  const title = { no_change: "No changes needed", fixed: "Adjusted the configuration", needs_human: "Needs you before merging", wait_upstream: "Waiting for a fix in nixpkgs" };
  const steps = (when: string, list: string[]) =>
    list.length ? [`**${when} merging:**`, "", ...list.map((s, i) => `${i + 1}. ${s}`), ""] : [];
  return [
    `### Update agent: ${labelOf(report, files, problems) === "broken" ? "Couldn't fix this" : title[report.verdict]}`,
    "",
    report.summary.trim(),
    "",
    ...steps("Before", report.before_merge),
    ...steps("After", report.after_merge),
    ...(files.length
      ? [`${sha ? `Pushed as \`${sha.slice(0, 12)}\`` : "Not pushed"}: ${files.map((f) => `\`${f}\``).join(", ")}`, ""]
      : []),
    ...(problems.length
      ? ["**Still failing:**", "", "~~~~text", problems.join("\n\n").replaceAll("~~~~", "~ ~ ~ ~").slice(0, 6000), "~~~~", ""]
      : []),
    ...(report.nixpkgs_patches?.length && sha
      ? ["The patched packages weren't built yet; nixbot does that now, which can take hours.", ""]
      : []),
    `*Written by ${model}. The hosts were evaluated, but nothing was started: check it before merging.*`,
  ].join("\n");
}

function nixpkgsPaths(repo: string, base: string, tip: string): [string, string] | null {
  const path = (rev: string) => {
    resetTo(repo, rev);
    const res = nix(repo, "eval", "--raw", `${FLAKE}#nixosConfigurations.glass.pkgs.path`, "--apply", "toString");
    if (!res.ok || !/^\/nix\/store\/[^/]+$/.test(res.out)) throw new Error(`no nixpkgs path: ${outputTail(res.err)}`);
    return res.out;
  };
  try {
    const [before, after] = [path(base), path(tip)];
    return before === after ? null : [before, after];
  } catch (e) {
    log(`    warn: ${(e as Error).message}`);
    return null;
  }
}

interface Outcome {
  report: Report;
  problems: string[];
  /** What still fails on Hydra. */
  upstream: HydraFailure[];
  /** The fix commit, if the agent changed something. */
  commit: string | null;
  files: string[];
}

interface Upstream {
  failures: HydraFailure[];
  pulls: Candidate[];
  ignore: string[];
}

async function review(
  repo: string, base: string, tip: string, update: string, body: string, first: string[], broken: Upstream, cfg: Toml, author: string[],
): Promise<Outcome> {
  const scratch = mkdtempSync(join(tmpdir(), "shinyflakes-agent-"));
  const [work, context, session] = ["work", "context", "session"].map((d) => join(scratch, d));
  try {
    for (const d of [work, context, session]) mkdirSync(d);
    // submodules, the private one included, stay empty in an archive
    const archive = join(scratch, "work.tar");
    git(repo, "archive", "--format=tar", `--output=${archive}`, tip);
    run(["tar", "-xf", archive, "-C", work]);
    writeFileSync(join(context, "update.diff"), git(repo, "show", update));
    if (body) writeFileSync(join(context, "pull-request.md"), body);
    writeFileSync(
      join(context, "instructions.md"),
      readFileSync(join(import.meta.dirname, "agent-prompt.md"), "utf8") +
        "\n# The repository's own instructions\n\nCommands in here aren't available to you.\n\n" +
        git(repo, "show", `${base}:AGENTS.md`),
    );
    const nixpkgs = nixpkgsPaths(repo, base, tip);

    let problems = first;
    let upstream = broken.failures;
    let unpatched: string[] = [];
    let prompt = `Review this update: ${INFO(repo, "%s", update)}`;
    for (let round = 1; ; round++) {
      const known = upstream.length ? [await upstreamProblem(upstream, broken.pulls, context)] : [];
      writeFileSync(join(context, "problems.txt"), [...problems, ...unpatched, ...known].join("\n\n") || "None.");
      log(`    agent round ${round}, ${problems.length} problems, ${upstream.length} broken upstream`);
      const report = runAgent({ work, context, session, nixpkgs }, cfg, prompt);
      log(`    ${report.verdict}: ${report.commit_subject || "(no commit)"}`);
      const { tree, refused } = workspaceTree(repo, work, tip, scratch);
      const edited = git(repo, "diff", "--name-only", tip, tree).split("\n").filter(Boolean);
      const patches = await applyPatches(repo, tip, report, author);
      let commit: string | null = null;
      if (refused.length) problems = [`These paths may not be changed; undo your edits there: ${refused.join(", ")}`];
      else if (edited.length || patches.head !== tip) {
        commit = patches.head;
        if (edited.length) {
          const edits = git(repo, ...author, "commit-tree", tree, "-p", tip, "-m", commitMessage(report));
          // the edits can't touch .tack, so they always apply on top of the patches
          git(repo, ...author, "cherry-pick", edits);
          commit = git(repo, "rev-parse", "HEAD");
        }
        problems = problemsOf(repo, base, commit);
      }
      // refused patches aren't on the branch, so they only matter to the agent
      unpatched = patches.refused;
      upstream = broken.failures;
      if (patches.head !== tip) {
        resetTo(repo, patches.head);
        upstream = await hydraFailures(repo, broken.ignore);
      }
      const files = commit ? git(repo, "diff", "--name-only", tip, commit).split("\n").filter(Boolean) : edited;
      const waits = report.verdict === "wait_upstream";
      // without edits, what failed before still fails
      if (
        (!problems.length && !unpatched.length && (!upstream.length || waits)) ||
        round === ROUNDS ||
        (!files.length && ["needs_human", "wait_upstream"].includes(report.verdict))
      ) {
        return { report, problems, upstream, commit: refused.length ? null : commit, files };
      }
      prompt =
        "Your edits and patches were checked. Fix what is in /context/problems.txt now, then report again on the whole update, " +
        "with every nixpkgs patch it needs: only the ones in your last report are kept.";
    }
  } finally {
    if (existsSync(session)) log(`    used ${usageOf(session)}`);
    rmSync(scratch, { recursive: true, force: true });
  }
}

export function commitMessage(report: Report): string {
  const subject = report.commit_subject.split("\n")[0].trim().slice(0, 100);
  const conventional = /^(fix|feat|chore|docs|refactor)(\([^)]*\))?: ./.test(subject) ? subject : `fix: ${subject || "adapt to the update"}`;
  // the marker would make it look like an update commit, which gets regenerated
  const summary = report.summary.split("\n").filter((l) => !UPDATE_MARKER_RE.test(l)).join("\n").trim();
  return `${conventional}\n\n${summary}`;
}

// --------------------------------------------------------------------------
// driver

const USAGE = `usage: shinyflakes-update-agent [options]

  --repo DIR       dedicated clone to work in (default: .)
  --remote NAME    default: origin
  --state FILE     remembers what was reviewed (default: agent-state.json next to the clone)
  --only GROUP     review this group even if it was reviewed before (repeatable)
  --dry-run        print the comment and the diff; never push, comment or save state
`;

async function main(): Promise<number> {
  const { values: args } = parseArgs({
    options: {
      repo: { type: "string", default: "." },
      remote: { type: "string", default: "origin" },
      state: { type: "string" },
      only: { type: "string", multiple: true, default: [] },
      "dry-run": { type: "boolean", default: false },
      help: { type: "boolean", short: "h", default: false },
    },
  });
  if (args.help) {
    process.stdout.write(USAGE);
    return 0;
  }
  const repo = resolve(args.repo);
  const dryRun = args["dry-run"];
  const stateFile = resolve(args.state ?? join(dirname(repo), "agent-state.json"));
  const state: Record<string, BranchState> = existsSync(stateFile) ? JSON.parse(readFileSync(stateFile, "utf8")) : {};
  const save = () => {
    if (!dryRun) writeFileSync(stateFile, JSON.stringify(state, null, 2) + "\n");
  };

  // an interrupted run may leave submodules on another commit; resetTo moves them back
  if (git(repo, "status", "--porcelain", "--untracked-files=no", "--ignore-submodules=all")) {
    log(`${repo} has local changes; use a dedicated clone`);
    return 2;
  }
  git(repo, "fetch", "--quiet", "--prune", args.remote);
  const config = parseToml(git(repo, "show", `${args.remote}/main:updates.toml`));
  const cfg: Toml = config.agent ?? {};
  if (!cfg.enabled) return 0;
  const main = git(repo, "rev-parse", `${args.remote}/${config.bot.base}`);
  const prefix: string = config.bot.branch_prefix;
  const author = ["-c", `user.name=${config.bot.name}`, "-c", `user.email=${config.bot.email}`];
  const heads = remoteBranches(repo, args.remote, prefix);
  for (const branch of Object.keys(state)) if (!heads.has(branch)) delete state[branch];

  // before any review: without the pull requests nobody would see its result
  const pulls = new Pulls(config.pulls.repo, config.bot.base, config.pulls.author, repo);
  if (!dryRun) pulls.load();
  const open = new Set(pulls.openBranches());

  let failed = 0;
  for (const [branch, tip] of heads) {
    const group = branch.slice(prefix.length);
    const forced = args.only.includes(group);
    if (args.only.length && !forced) continue;
    // not opened yet, or closed by hand
    if (!dryRun && !open.has(branch)) continue;
    try {
      const update = updateCommit(repo, main, tip);
      if (!update) continue;
      const base = git(repo, "merge-base", main, tip);
      const key = patchId(repo, update);
      const st: BranchState = !forced && state[branch]?.key === key ? state[branch] : { key, reviewed: false, attempts: 0 };
      state[branch] = st;
      const subject = INFO(repo, "%s", update);

      const problems: string[] = [];
      const bump = !st.reviewed && (forced || isVersionBump(group, subject));
      if (st.ci !== tip && !st.waiting) {
        const failures = await ciFailures(cfg.ci, tip);
        if (failures) st.ci = tip;
        problems.push(...(failures ?? []));
      }
      // on hold while nixpkgs is broken and no patch is on the branch
      const failures = fixCommits(repo, base, tip).some((sha) => patchIn(repo, sha)) ? [] : brokenIn(repo, update);
      const found = failures.length ? await candidates(failures) : [];
      const seen = found.map((c) => `${c.number}:${c.state}`);
      const news = failures.length > 0 && (!st.candidates || seen.some((c) => !st.candidates!.includes(c)));
      // another pull request is a new chance, whatever was tried before
      if (news && st.candidates) st.attempts = 0;
      const outOfTries = st.attempts >= (cfg.max_attempts ?? 3);
      // a pin update can break or deprecate anything, so look before CI does
      if (!outOfTries && st.checked !== tip && (bump || news || problems.length || group.startsWith("tack-"))) {
        log(`==> ${branch}: evaluating`);
        problems.unshift(...problemsOf(repo, base, tip));
        st.checked = tip;
      }
      if (outOfTries || (!bump && !news && !problems.length)) {
        save();
        continue;
      }

      log(`==> ${branch}: ${subject}`);
      st.attempts++;
      save();
      const body = dryRun ? "" : (pulls.body(branch) ?? "");
      const broken = { failures, pulls: found, ignore: config.tack?.hydra?.ignore ?? [] };
      const { report, problems: left, upstream, commit, files } = await review(repo, base, tip, update, body, problems, broken, cfg, author);
      if (upstream.length && !left.length) report.verdict = "wait_upstream";
      const push = commit !== null && !left.length && !(upstream.length && report.nixpkgs_patches?.length);
      const text = renderReport(report, cfg.model, files, left, push && !dryRun ? commit : null);
      if (dryRun) {
        console.log(text + "\n");
        if (commit) console.log(git(repo, "diff", tip, commit));
        continue;
      }
      if (push) {
        // the updater may have replaced the branch meanwhile; then the next run starts over
        git(repo, "push", "--quiet", ...(upstream.length ? ["--push-option=skip-ci"] : []), `--force-with-lease=refs/heads/${branch}:${tip}`, args.remote, `${commit}:refs/heads/${branch}`);
        st.checked = commit!;
        pulls.resubmit(branch, commit!);
      } else if (remoteBranches(repo, args.remote, prefix).get(branch) !== tip) {
        // the lease above notices this only when there is something to push
        throw new Error("the branch changed during the review");
      }
      pulls.comment(branch, text);
      const label = labelOf(report, files, left);
      pulls.label(branch, [label], (["broken", "needs-you", "reviewed", "upstream"] as const).filter((l) => l !== label));
      st.waiting = label === "needs-you";
      st.reviewed = true;
      if (failures.length) st.candidates = [...new Set([...(st.candidates ?? []), ...seen])];
      save();
    } catch (e) {
      const message = (e as Error).message;
      log(`    ${branch} FAILED: ${message}`);
      failed++;
      const st = state[branch];
      if (st) {
        // look at the same commit again next time
        delete st.checked;
        delete st.ci;
      }
      if (OUTAGE_RE.test(message)) {
        // no use in trying the others, and it doesn't count as an attempt
        if (st?.attempts) st.attempts--;
        break;
      }
    }
  }
  save();
  return failed ? 1 : 0;
}

if (process.argv[1] && basename(process.argv[1]) === "agent.mts") process.exitCode = await main();
