import assert from "node:assert/strict";
import { test } from "node:test";
import { type Release, releasesBetween, renderPackages, repoOfUrl, truncate } from "./changelog.mts";

const releases = (...tags: string[]): Release[] =>
  tags.map((t) => ({ tag_name: t.replace("!", ""), html_url: "", prerelease: t.endsWith("!") }));
const between = (from: string, to: string, ...tags: string[]) =>
  releasesBetween(releases(...tags), from, to).map((r) => r.tag_name);

test("releases between two image tags, newest first", () => {
  assert.deepEqual(between("release-4.0.1.10", "release-4.0.3.30", "v5.0.0.1!", "v4.0.2.20", "v4.0.3.30", "v4.0.2.25!", "v4.0.1.10"), [
    "v4.0.3.30",
    "v4.0.2.20",
  ]);
});

test("the target's prefix picks the component", () => {
  assert.deepEqual(between("4.18", "4.19", "docker/4.19.2-r0", "4.19.2", "4.19.0", "4.18.1"), ["4.19.2", "4.19.0"]);
  assert.deepEqual(between("1.8", "1.9", "liwan-v1.9.0", "other-v1.8.5"), ["liwan-v1.9.0"]);
});

test("a prerelease only counts as the target", () => {
  assert.deepEqual(between("v1.0.0", "v2.0.0", "v2.0.0!", "v1.5.0!"), ["v2.0.0"]);
});

test("no release of the new version means no notes", () => {
  assert.deepEqual(between("v2026.8.1", "v2026.8.16", "v1.1.1", "v1.1.0"), []);
});

test("GitHub repositories in labels and Nix files", () => {
  assert.equal(repoOfUrl("https://github.com/element-hq/synapse.git"), "element-hq/synapse");
  assert.equal(repoOfUrl("https://github.com/hotio/sonarr/tree/release"), "hotio/sonarr");
  assert.equal(repoOfUrl("github.com/corazawaf/coraza-caddy/v2"), "corazawaf/coraza-caddy");
  assert.equal(repoOfUrl("https://codeberg.org/forgejo/forgejo"), null);
});

test("truncating closes code blocks and details", () => {
  const cut = truncate(`<details>\n\`\`\`sh\n${"x\n".repeat(50)}\`\`\`\n</details>`, 40);
  assert.match(cut, /```\n\n<\/details>\n\n\*\(shortened\)\*$/);
  assert.equal(truncate("short", 40), "short");
});

test("hosts with the same change share a line", () => {
  const d = (name: string, from: string, to: string, selection: string) => ({
    name,
    kind: "version",
    selection,
    versions: [{ kind: "changed", old: { name: from }, new: { name: to } }],
  });
  const text = renderPackages(
    new Map([
      ["glass", [d("git", "1", "2", "Unselected"), d("zfs", "1", "2", "Unselected")]],
      ["crystal", [d("git", "1", "2", "Selected")]],
    ]),
  );
  assert.match(text, /1 installed packages[\s\S]*- `git` 1 → 2\n[\s\S]*1 services[\s\S]*- `zfs` 1 → 2 \(glass\)/);
});
