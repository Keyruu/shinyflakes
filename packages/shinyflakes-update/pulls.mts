/** Pull requests of update branches on Tangled. */

import { log, run } from "./lib.mts";

interface Pull {
  uri: string;
  state: string;
  body: string;
}

/**
 * Tangled pull requests through the `tangled` CLI, which must already be
 * logged in as the bot. The record doesn't name its source branch in the
 * listing, so the body carries it in a marker line; only the bot's own pull
 * requests count, so nobody else's body can steer it.
 */
export class Pulls {
  private byBranch = new Map<string, Pull[]>();
  private readonly marker = /^shinyflakes-update branch: `([^`]+)`$/gm;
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
  resubmit(branch: string): void {
    const open = this.open(branch);
    if (open) this.tangled("pull", "resubmit", open.uri, "--source-branch", branch);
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
      value?: { body?: string };
    }[];
    for (const p of all) {
      if (p.author?.handle !== this.author && p.author?.did !== this.author) continue;
      // the last one: the changelog above it quotes text we don't control
      const m = [...(p.value?.body ?? "").matchAll(this.marker)].at(-1);
      if (!m) continue;
      this.byBranch.set(m[1], [...(this.byBranch.get(m[1]) ?? []), { uri: p.uri, state: p.state, body: p.value?.body ?? "" }]);
    }
  }

  private open(branch: string): Pull | undefined {
    return this.byBranch.get(branch)?.find((p) => p.state === "open");
  }

  /**
   * After a push: a new version of the open pull request, or a new one. An
   * unchanged branch only gets one if it never had any, so a pull request
   * closed by hand stays closed until the update moves on.
   */
  async sync(branch: string, pushed: boolean, title: string, makeBody: () => Promise<string>): Promise<void> {
    const open = this.open(branch);
    if (open) {
      if (!pushed) return;
      log(`    resubmit ${open.uri}`);
      this.tangled("pull", "resubmit", open.uri, "--source-branch", branch);
      const body = await makeBody();
      this.tangled("pull", "edit", open.uri, `--title=${title}`, `--body=${body}`);
      return;
    }
    if (!pushed && this.byBranch.has(branch)) return;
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
