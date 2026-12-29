/**
 * Mirrors main and tags of the configured knot repos to GitHub: all of them
 * on start, then each one when it is pushed to. Never forces: a repo with
 * commits only on GitHub fails.
 */
import { execFile } from "node:child_process";
import { join } from "node:path";
import { promisify } from "node:util";
import type { Handler } from "./stream.mts";

const exec = promisify(execFile);

// git runs this in a shell, so the token never appears in arguments
const credentialHelper = (owner: string) =>
  `!f() { echo username=x-access-token; echo "password=$(cat "$CREDENTIALS_DIRECTORY/github-${owner}")"; }; f`;

async function git(...args: string[]): Promise<void> {
  const { stdout, stderr } = await exec("git", args, { timeout: 5 * 60_000 }).catch((error) => {
    // push --porcelain reports why a ref was rejected on stdout
    throw new Error([`git ${args.includes("push") ? "push" : args.join(" ")} failed`, error.stderr, error.stdout].filter(Boolean).join("\n"));
  });
  process.stdout.write(stdout);
  process.stderr.write(stderr);
}

export function githubMirror(options: {
  knot: string;
  target: string;
  stateDir: string;
  /** GitHub owner/name to knot repo DID */
  repos: Record<string, string>;
}): Handler {
  const { knot, target, stateDir, repos } = options;

  async function mirror(name: string, did: string): Promise<void> {
    const dir = join(stateDir, `${name}.git`);
    await git("init", "--quiet", "--bare", dir);
    await git(
      "-C", dir, "fetch", "--quiet", "--no-tags", `${knot}/${did}`,
      "+refs/heads/main:refs/heads/main", "+refs/tags/*:refs/tags/*",
    );
    await git(
      "-C", dir, "-c", `credential.https://github.com.helper=${credentialHelper(name.split("/")[0])}`,
      "push", "--porcelain", `${target}/${name}`, "refs/heads/main", "refs/tags/*",
    );
  }

  return {
    name: "github-mirror",
    async start() {
      // tries every repo before giving up, so one can't block the others
      const failures: string[] = [];
      for (const [name, did] of Object.entries(repos)) {
        await mirror(name, did).catch((error) => failures.push(`${name}: ${error.message}`));
      }
      if (failures.length > 0) throw new Error(failures.join("\n"));
    },
    async handle(event) {
      if (event.kind !== "push") return;
      if (!event.edits.some(({ name }) => name === "refs/heads/main" || name.startsWith("refs/tags/"))) return;
      for (const [name, did] of Object.entries(repos)) if (did === event.repo) await mirror(name, did);
    },
  };
}
