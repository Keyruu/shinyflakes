/** Pull requests of update branches on Tangled. */

import { log, run } from "./lib.mts";

interface Pull {
  uri: string;
  state: string;
  body: string;
  /** The branch's tree it was last brought up to date with. */
  tree?: string;
}

/** Last lines of a body, which tie a pull request to its branch and version. */
export function markers(branch: string, tree: string): string {
  return `shinyflakes-update tree: \`${tree}\`\n\nshinyflakes-update branch: \`${branch}\``;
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

  private tangled(...args: string[]): string {
    return run(["tangled", ...args, "--repo", this.repo], this.cwd, true, { TANGLED_INTERACTIVE: "never" });
  }

  load(): void {
    const all = JSON.parse(this.tangled("pull", "list", "--state", "all", "--limit", "1000", "--template", "json") || "[]") as {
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
      const pull = { uri: p.uri, state: p.state, body, tree: marker(body, "tree") };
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
  async sync(branch: string, head: string, tree: string, title: string, makeBody: () => Promise<string>): Promise<void> {
    const open = this.open(branch);
    if (open) {
      if (open.tree === tree) return;
      log(`    resubmit ${open.uri}`);
      // naming the commit fails, instead of doing nothing, if Tangled hasn't seen the push yet
      this.tangled("pull", "resubmit", open.uri, "--source-branch", branch, "--head", head);
      const body = await makeBody();
      this.tangled("pull", "edit", open.uri, `--title=${title}`, `--body=${body}`);
      return;
    }
    if (this.byBranch.get(branch)?.some((p) => p.tree === tree)) return;
    log("    open pull request");
    const body = await makeBody();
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
