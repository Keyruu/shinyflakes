/**
 * Mirrors main and tags of the configured knot repos to GitHub: all of them
 * on connect, then each one as the knot's event stream reports a push to it.
 * Never forces: a repo with commits only on GitHub fails. Any failure exits,
 * and systemd restarts the service, which mirrors everything again.
 */
import { execFileSync } from "node:child_process";
import { join } from "node:path";

function env(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(`${name} is not set`);
  return value;
}

const knot = env("KNOT_URL");
const target = env("TARGET_URL");
const stateDir = env("STATE_DIRECTORY");
/** GitHub repo name to knot repo DID */
const repos: Record<string, string> = JSON.parse(env("REPOS"));

// git runs this in a shell, so the token never appears in arguments
const credentialHelper =
  '!f() { echo username=x-access-token; echo "password=$(cat "$CREDENTIALS_DIRECTORY/github")"; }; f';

function git(...args: string[]): void {
  execFileSync("git", args, { stdio: "inherit", timeout: 5 * 60_000 });
}

function mirror(name: string, did: string): boolean {
  const dir = join(stateDir, `${name}.git`);
  try {
    git("init", "--quiet", "--bare", dir);
    git(
      "-C", dir, "fetch", "--quiet", "--no-tags", `${knot}/${did}`,
      "+refs/heads/main:refs/heads/main", "+refs/tags/*:refs/tags/*",
    );
    git(
      "-C", dir, "-c", `credential.https://github.com.helper=${credentialHelper}`,
      "push", "--porcelain", `${target}/${name}`, "refs/heads/main", "refs/tags/*",
    );
    return true;
  } catch (error) {
    console.error(`mirroring ${name} failed: ${error instanceof Error ? error.message : error}`);
    return false;
  }
}

/** Tries every given repo before giving up, so one can't block the others. */
function mirrorAll(entries: [string, string][]): void {
  const results = entries.map(([name, did]) => mirror(name, did));
  if (results.includes(false)) process.exit(1);
}

const ws = new WebSocket(`${knot.replace(/^http/, "ws")}/xrpc/com.atproto.sync.subscribeRepos`);
ws.binaryType = "arraybuffer";
ws.onopen = () => {
  console.log("connected to the knot");
  mirrorAll(Object.entries(repos));
};
ws.onmessage = ({ data }: MessageEvent<ArrayBuffer>) => {
  // Frames are CBOR, but its strings are plain bytes: no need to decode. A
  // false match only costs a push with nothing to do.
  const frame = Buffer.from(data).toString("latin1");
  if (!frame.includes("org.tangled.git.pushEvent")) return;
  mirrorAll(Object.entries(repos).filter(([, did]) => frame.includes(did)));
};
ws.onclose = ({ code }) => {
  console.error(`knot closed the event stream (${code})`);
  process.exit(1);
};
