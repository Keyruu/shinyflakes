/** Pull requests of update branches on Tangled. */

import { log, run, runRetrying } from "./lib.mts";

interface Pull {
  uri: string;
  state: string;
  body: string;
  /** The branch's tree it was last brought up to date with. */
  tree?: string;
  /** Patch id of the update it was last brought up to date with. */
  version?: string;
}

/** Labels are for people; nothing here reads them back. The value is the color. */
const LABELS = {
  /** The agent: something has to be done before merging. */
  "needs-you": "d97706",
  /** The agent: nothing to do before merging. */
  reviewed: "16a34a",
  /** Evaluation or build fails. */
  broken: "dc2626",
  /** nixpkgs itself is broken; waits for a fix there. */
  upstream: "0891b2",
  /** A new major version. */
  major: "7c3aed",
};
export type Label = keyof typeof LABELS;

export interface Update {
  head: string;
  tree: string;
  version: string;
  title: string;
  labels: Label[];
  makeBody: () => Promise<string>;
}

/** Last lines of a body, which tie a pull request to its branch and version. */
export function markers(branch: string, tree: string, version: string): string {
  return [["version", version], ["tree", tree], ["branch", branch]]
    .map(([key, value]) => `shinyflakes-update ${key}: \`${value}\``)
    .join("\n\n");
}

/** The last match counts: the changelog above quotes text we don't control. */
function marker(body: string, key: string): string | undefined {
  return [...body.matchAll(new RegExp(`^shinyflakes-update ${key}: \`([^\`]+)\`$`, "gm"))].at(-1)?.[1];
}

/**
 * Tangled pull requests through the `tangled` CLI, which must already be
 * logged in as the bot. The record doesn't name its source branch in the
 * listing, so the body carries it in a marker line; only the bot's own pull
 * requests count, so nobody else's body can steer it.
 */
export class Pulls {
  private byBranch = new Map<string, Pull[]>();
  /** Whether the labels exist; undefined until the first use. */
  private labelsReady?: boolean;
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

  /** The body of the branch's open pull request. */
  body(branch: string): string | undefined {
    return this.open(branch)?.body;
  }

  /** A new version of the open pull request, from the pushed branch. */
  resubmit(branch: string, head: string): void {
    const open = this.open(branch);
    if (open) this.tangled("pull", "resubmit", open.uri, "--source-branch", branch, "--head", head);
  }

  comment(branch: string, text: string): void {
    const open = this.open(branch);
    if (open) this.tangled("comment", "create", open.uri, `--body=${text}`);
  }

  /** A missing label must not hold up the pull request, so failures are only logged. */
  label(branch: string, add: Label[], remove: Label[] = []): void {
    try {
      this.relabel(this.open(branch), add, remove);
    } catch (e) {
      log(`    warn: labels: ${(e as Error).message}`);
    }
  }

  private relabel(pull: Pull | undefined, add: Label[], remove: Label[]): void {
    if (!pull || (!add.length && !remove.length) || !this.createLabels()) return;
    this.tangled("pull", "label", pull.uri, ...add, ...remove.map((l) => `--remove=${l}`));
  }

  private createLabels(): boolean {
    if (this.labelsReady !== undefined) return this.labelsReady;
    try {
      const listed = JSON.parse(this.tangled("label", "list", "--limit", "1000", "--template", "json") || "[]") as { key: string }[];
      for (const [name, color] of Object.entries(LABELS)) {
        if (!listed.some((l) => l.key === name)) this.tangled("label", "create", name, "--background", color);
      }
      this.labelsReady = true;
    } catch (e) {
      log(`    warn: no labels in this run: ${(e as Error).message}`);
      this.labelsReady = false;
    }
    return this.labelsReady;
  }

  private tangled(...args: string[]): string {
    return run(["tangled", ...args, "--repo", this.repo], this.cwd, true, { TANGLED_INTERACTIVE: "never" });
  }

  load(): void {
    const list = ["tangled", "pull", "list", "--state", "all", "--limit", "1000", "--template", "json", "--repo", this.repo];
    const all = JSON.parse(runRetrying(list, this.cwd, { TANGLED_INTERACTIVE: "never" }) || "[]") as {
      uri: string;
      state: string;
      author?: { did?: string; handle?: string };
      value?: { body?: { text?: string } };
    }[];
    for (const p of all) {
      if (p.author?.handle !== this.author && p.author?.did !== this.author) continue;
      const body = p.value?.body?.text ?? "";
      const branch = marker(body, "branch");
      if (!branch) continue;
      const pull = { uri: p.uri, state: p.state, body, tree: marker(body, "tree"), version: marker(body, "version") };
      this.byBranch.set(branch, [...(this.byBranch.get(branch) ?? []), pull]);
    }
  }

  /** Branches with an open pull request. */
  openBranches(): string[] {
    return [...this.byBranch.keys()].filter((b) => this.open(b));
  }

  private open(branch: string): Pull | undefined {
    return this.byBranch.get(branch)?.find((p) => p.state === "open");
  }

  /**
   * Brings the pull request up to date with the pushed branch: a new version
   * of the open one, or a new one. The body, written last, records the tree, so
   * whatever failed is retried on the next run, and a pull request closed by
   * hand stays closed until the branch changes.
   */
  async sync(branch: string, { head, tree, version, title, labels, makeBody }: Update): Promise<void> {
    const open = this.open(branch);
    if (open) {
      if (open.tree === tree) return;
      log(`    resubmit ${open.uri}`);
      // naming the commit fails, instead of doing nothing, if Tangled hasn't seen the push yet
      this.tangled("pull", "resubmit", open.uri, "--source-branch", branch, "--head", head);
      if (open.version === version) this.label(branch, labels);
      // what was said about another version must not vouch for this one, so here a failure counts
      else this.relabel(open, labels, (Object.keys(LABELS) as Label[]).filter((l) => !labels.includes(l)));
      const body = await makeBody();
      this.tangled("pull", "edit", open.uri, `--title=${title}`, `--body=${body}`);
      return;
    }
    if (this.byBranch.get(branch)?.some((p) => p.tree === tree)) return;
    log("    open pull request");
    const body = await makeBody();
    const out = this.tangled("pull", "create", "--from", branch, "--to", this.target, `--title=${title}`, `--body=${body}`);
    if (out) log(`    ${out.split("\n").at(-1)}`);
    const uri = /at:\/\/\S+/.exec(out)?.[0];
    if (!uri) return;
    this.byBranch.set(branch, [{ uri, state: "open", body, tree, version }, ...(this.byBranch.get(branch) ?? [])]);
    this.label(branch, labels);
  }

  close(branch: string): void {
    const open = this.open(branch);
    if (!open) return;
    log(`    close ${open.uri}`);
    this.tangled("pull", "close", open.uri);
  }
}
