/** Runs the updater against a throwaway remote, with stubs for the tools that need the network. */

import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test, type TestContext } from "node:test";

const CONFIG = {
  bot: { name: "bot", email: "bot@example.org", base: "main", branch_prefix: "update/" },
  tack: { enabled: false },
  pulls: { enabled: true, repo: "example.org/repo", author: "bot.example.org" },
  sources: { paths: ["packages"] },
  images: { paths: ["modules"] },
};

const STUBS = {
  // the config is JSON here, so parsing TOML needs no Nix
  "nix-instantiate": `while [ "$1" != s ]; do shift; done; printf %s "$2"`,
  skopeo: `for ref; do :; done
case "$ref" in *:*:*@*) echo "both a tag and digest" >&2; exit 1 ;; esac
case " $* " in
  *" list-tags "*) name=$(basename "$ref"); printf '{"Tags":["%s"]}' "$(sed 's/ /","/g' "$STATE/tags-$name")" ;;
  *" --raw "*) echo '{"manifests":[{"platform":{"os":"linux","architecture":"amd64"}}]}' ;;
  *) echo '{}' ;;
esac`,
  "nix-update": `sed -i 's/version = "1"/version = "2"/' packages/tool.nix`,
  npm: `case "$1" in
  view) cat "$STATE/npm-$2" ;;
  update) echo "$*" > "$STATE/npm-update"; echo '{"packages":{}}' > package-lock.json ;;
esac`,
  "prefetch-npm-deps": "echo sha256-new",
  tangled: `if [ "$1 $2" = "label list" ]; then cat "$STATE/labels" 2>/dev/null || echo "[]"; exit; fi
if [ "$2" = list ]; then cat "$STATE/pulls" 2>/dev/null || echo "[]"; exit; fi
[ -e "$STATE/tangled-error" ] && { echo down >&2; exit 1; }
for a; do case "$a" in --body=*) printf %s "\${a#--body=}" > "$STATE/body" ;; *) printf '%s ' "$a" >> "$STATE/calls" ;; esac; done
echo >> "$STATE/calls"
[ "$2" = create ] && echo "Created https://tangled.org/at://did:plc:x/org.tangled.track.ticket/1"
true`,
  tack: `[ -e "$STATE/tack-flaky" ] && { rm "$STATE/tack-flaky"; echo "not found" >&2; exit 1; }
case "$1" in
  update) cp "$STATE/channel" .tack/pins.lock.json ;;
  patch) [ -e "$STATE/patch-error" ] && { echo "already applied" >&2; exit 1; }
    head=$(cat "$STATE/pull-head")
    printf '{"nixpkgs":{"rev":"%s","patched":{"patches":[{"source":"%s","head":"%s"}]}}}' "$(cat "$STATE/channel" | cut -c 20-23)" "$4" "$head" > .tack/pins.lock.json ;;
esac`,
  // one host, which needs a package no cache has until it is patched
  nix: `if [ -e "$STATE/nix-error" ]; then cat "$STATE/nix-error" >&2; exit 1; fi
drv=/nix/store/${"a".repeat(32)}-office-1.2.drv
case "$*" in
  *attrNames*) echo '["host"]' ;;
  "build --dry-run"*) grep -q patched .tack/pins.lock.json || echo "  $drv" >&2 ;;
  "derivation show"*) echo "{\\"$drv\\":{\\"outputs\\":{\\"out\\":{\\"path\\":\\"/nix/store/${"b".repeat(32)}-office-1.2\\"}}}}" ;;
esac`,
};

function setup(t: TestContext) {
  const dir = mkdtempSync(join(tmpdir(), "shinyflakes-update-test-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const [remote, work, clone, bin, state] = ["remote.git", "work", "clone", "bin", "state"].map((d) => join(dir, d));
  for (const d of [bin, state]) mkdirSync(d);
  for (const [name, script] of Object.entries(STUBS)) {
    writeFileSync(join(bin, name), `#!/bin/sh\n${script}\n`);
    chmodSync(join(bin, name), 0o755);
  }
  const env = {
    ...process.env,
    PATH: `${bin}:${process.env.PATH}`,
    STATE: state,
    RETRY_DELAY_MS: "0",
    GIT_CONFIG_GLOBAL: join(dir, "gitconfig"),
    // Hydra has a log of every package; the cache has what built
    NODE_OPTIONS: `--import=data:text/javascript,${encodeURIComponent(
      `import { existsSync } from "node:fs";
      globalThis.fetch = async (url) => new Response(null, { status: url.includes("cache.") && !existsSync(process.env.STATE + "/cached") ? 404 : 200 });`,
    )}`,
  };
  writeFileSync(env.GIT_CONFIG_GLOBAL, "[user]\nname = dev\nemail = dev@example.org\n");
  const sh = (cwd: string, cmd: string, ...args: string[]) => {
    const res = spawnSync(cmd, args, { cwd, env, encoding: "utf8" });
    assert.equal(res.status, 0, `${cmd} ${args.join(" ")}\n${res.stderr}`);
    return res.stdout.trim();
  };
  const write = (file: string, text: string) => writeFileSync(join(work, file), text);
  const commit = (branch: string, message: string) => {
    sh(work, "git", "add", "--all");
    sh(work, "git", "commit", "--quiet", "-m", message);
    sh(work, "git", "push", "--quiet", "origin", `HEAD:${branch}`);
  };

  sh(dir, "git", "init", "--quiet", "--bare", "-b", "main", remote);
  sh(remote, "git", "config", "receive.advertisePushOptions", "true");
  writeFileSync(join(remote, "hooks/post-receive"), '#!/bin/sh\nwhile read -r _ _ ref; do echo "$ref $GIT_PUSH_OPTION_0" >> "$STATE/pushes"; done\n', { mode: 0o755 });
  sh(dir, "git", "clone", "--quiet", remote, work);
  for (const d of ["modules", "packages"]) mkdirSync(join(work, d));
  write("updates.toml", JSON.stringify(CONFIG));
  const image = (name: string, comment = "") => `{\n${comment}  image = "example.org/${name}:v1.0";\n}\n`;
  write("modules/app.nix", image("app") + "\n\n\n\n# end\n");
  write("modules/server.nix", image("server", "  # update: group=pair\n"));
  write("modules/ml.nix", image("ml", "  # update: group=pair\n"));
  write("packages/tool.nix", '{\n  # update: nix-update\n  version = "1";\n}\n');
  commit("main", "init");
  sh(dir, "git", "clone", "--quiet", remote, clone);

  const run = (...args: string[]) => {
    const script = join(import.meta.dirname, "update.mts");
    const res = spawnSync(process.execPath, [script, "--repo", clone, ...args], { env, encoding: "utf8" });
    return { status: res.status, out: res.stderr + res.stdout };
  };
  const tags = (name: string, list: string) => writeFileSync(join(state, `tags-${name}`), list);
  for (const name of ["app", "server", "ml"]) tags(name, "v1.0");
  const labels = (...keys: string[]) => writeFileSync(join(state, "labels"), JSON.stringify(keys.map((key) => ({ key }))));
  labels("needs-you", "reviewed", "broken", "upstream", "major");
  return {
    tags,
    npm: (name: string, latest: string, ages: Record<string, number>) => {
      const time = Object.fromEntries(Object.entries(ages).map(([v, days]) => [v, new Date(Date.now() - days * 86_400_000)]));
      writeFileSync(join(state, `npm-${name}`), JSON.stringify({ versions: Object.keys(ages), time, "dist-tags": { latest } }));
    },
    state: (file: string, text: string | null) =>
      text === null ? rmSync(join(state, file), { force: true }) : writeFileSync(join(state, file), text),
    /** The last push and its options. */
    pushed: () => readFileSync(join(state, "pushes"), "utf8").trim().split("\n").at(-1),
    mkdir: (d: string) => mkdirSync(join(work, d)),
    npmUpdate: () => readFileSync(join(state, "npm-update"), "utf8"),
    labels,
    brokenLabels: () => writeFileSync(join(state, "labels"), "down"),
    write,
    commit,
    nixError: (text: string) => writeFileSync(join(state, "nix-error"), text),
    checkout: (branch: string) => {
      sh(work, "git", "fetch", "--quiet", "origin");
      sh(work, "git", "checkout", "--quiet", "-B", "local", `origin/${branch}`);
    },
    read: (file: string) => readFileSync(join(work, file), "utf8"),
    branches: () => sh(remote, "git", "for-each-ref", "--format=%(refname:lstrip=2)", "refs/heads/update").split("\n").filter(Boolean),
    show: (branch: string, file: string) => sh(remote, "git", "show", `${branch}:${file}`),
    rev: (branch: string) => sh(remote, "git", "rev-parse", branch),
    log: (branch: string) => sh(remote, "git", "log", "--format=%an: %s", `main..${branch}`).split("\n"),
    deleteBranch: (branch: string) => sh(remote, "git", "update-ref", "-d", `refs/heads/${branch}`),
    update: (...args: string[]) => run("--no-pulls", ...args),
    updateWithPulls: (...args: string[]) => run(...args),
    /** What `tangled pull list` returns; bodies and titles are markdown objects. */
    pulls: (...list: { state: string; body: string }[]) => {
      const markdown = (text: string) => ({ $type: "org.tangled.markup.markdown", text });
      const records = list.map(({ state, body }, i) => ({
        uri: `at://did:plc:x/org.tangled.track.ticket/${i + 1}`,
        state,
        author: { did: "did:plc:bot", handle: "bot.example.org" },
        value: { title: markdown("title"), body: markdown(body) },
      }));
      writeFileSync(join(state, "pulls"), JSON.stringify(records));
    },
    tangledDown: (down: boolean) =>
      down ? writeFileSync(join(state, "tangled-error"), "") : rmSync(join(state, "tangled-error")),
    body: () => readFileSync(join(state, "body"), "utf8"),
    /** Write commands since the last call. */
    calls: () => {
      const file = join(state, "calls");
      const text = existsSync(file) ? readFileSync(file, "utf8") : "";
      rmSync(file, { force: true });
      return text.split("\n").filter(Boolean);
    },
  };
}

const APP = "update/image-app";

test("fixes on a branch survive new versions and a moving base", (t) => {
  const r = setup(t);
  r.tags("app", "v1.0 v2.0");
  assert.equal(r.update("--only", "image-app").status, 0);
  r.checkout(APP);
  r.write("modules/app.nix", r.read("modules/app.nix").replace("# end", "# fixed"));
  r.commit(APP, "fix: adjust app");
  const before = r.rev(APP);

  assert.match(r.update("--only", "image-app").out, /already has this tree/);
  assert.equal(r.rev(APP), before);

  r.checkout("main");
  r.write("other", "x");
  r.commit("main", "move base");
  r.tags("app", "v1.0 v2.0 v3.0");
  assert.equal(r.update("--only", "image-app").status, 0);
  assert.match(r.show(APP, "modules/app.nix"), /app:v3\.0[^]*# fixed/);
  assert.deepEqual(r.log(APP), ["dev: fix: adjust app", "bot: chore(deps): update image example.org/app to v3.0"]);
});

test("a fix that no longer applies leaves the branch alone", (t) => {
  const r = setup(t);
  r.tags("app", "v1.0 v2.0");
  r.update("--only", "image-app");
  r.checkout(APP);
  r.write("modules/app.nix", r.read("modules/app.nix").replace('v2.0";', 'v2.0"; # pinned'));
  r.commit(APP, "fix: conflicting");
  const before = r.rev(APP);
  r.tags("app", "v1.0 v2.0 v3.0");
  r.tags("server", "v1.0 v1.1");
  r.tags("ml", "v1.0 v1.1");
  const res = r.update("--kind", "image");
  assert.equal(res.status, 1);
  assert.match(res.out, /no longer applies/);
  assert.equal(r.rev(APP), before);
  assert.ok(r.branches().includes("update/image-pair"), "later groups still run");
});

test("a broken build is pushed, a transient failure isn't", (t) => {
  const r = setup(t);
  r.nixError("error: unable to download 'https://example.org'");
  assert.equal(r.update("--only", "pkg-tool").status, 1);
  assert.deepEqual(r.branches(), []);

  r.nixError("error: attribute 'gone' missing");
  assert.match(r.update("--only", "pkg-tool", "--dry-run").out, /### Needs fixes[^]*attribute 'gone' missing/);
  const res = r.update("--only", "pkg-tool");
  assert.equal(res.status, 0);
  assert.match(res.out, /needs fixes: update\/pkg-tool/);
  assert.match(r.show("update/pkg-tool", "packages/tool.nix"), /version = "2"/);
});

test("grouped images move together, to a tag they all have", (t) => {
  const r = setup(t);
  r.tags("server", "v1.0 v1.1 v1.2");
  r.tags("ml", "v1.0 v1.1");
  assert.equal(r.update("--kind", "image").status, 0);
  assert.deepEqual(r.branches(), ["update/image-pair"]);
  assert.match(r.show("update/image-pair", "modules/server.nix"), /server:v1\.1"/);
  assert.match(r.show("update/image-pair", "modules/ml.nix"), /ml:v1\.1"/);
  assert.deepEqual(r.log("update/image-pair"), ["bot: chore(deps): update image group pair to v1.1"]);
});

test("branches of landed updates and removed groups are pruned, unless they carry fixes", (t) => {
  const r = setup(t);
  for (const name of ["app", "server", "ml"]) r.tags(name, "v1.0 v1.1");
  r.update();
  assert.deepEqual(r.branches(), [APP, "update/image-pair", "update/pkg-tool"]);
  r.checkout("update/image-pair");
  r.write("extra", "x");
  r.commit("update/image-pair", "fix: extra");
  // the app update lands together with the removal of the pair
  r.checkout(APP);
  r.write("modules/server.nix", "{ }\n");
  r.write("modules/ml.nix", "{ }\n");
  r.commit("main", "remove the pair");

  // a partial run doesn't know all groups
  r.update("--only", "pkg-tool");
  assert.equal(r.branches().length, 3);
  assert.match(r.update().out, /keep update\/image-pair: 1 fixes/);
  assert.deepEqual(r.branches(), ["update/image-pair", "update/pkg-tool"]);
});

test("pull requests follow their branch, and failed steps are retried", (t) => {
  const r = setup(t);
  const only = ["--only", "image-app"];
  r.tags("app", "v1.0 v2.0");
  r.tangledDown(true);
  assert.equal(r.updateWithPulls(...only).status, 1);
  assert.deepEqual(r.branches(), [APP], "the branch is pushed anyway");

  r.tangledDown(false);
  assert.equal(r.updateWithPulls(...only).status, 0);
  assert.match(r.calls().join(), /^pull create --from update\/image-app /);
  const v2 = r.body();
  assert.match(v2, /\n\nshinyflakes-update branch: `update\/image-app`$/);

  // up to date, or closed by hand
  for (const state of ["open", "closed"]) {
    r.pulls({ state, body: v2 });
    assert.equal(r.updateWithPulls(...only).status, 0);
    assert.deepEqual(r.calls(), []);
  }

  // a new version whose pull request steps fail is caught up later
  r.pulls({ state: "open", body: v2 });
  r.tags("app", "v1.0 v2.0 v3.0");
  r.tangledDown(true);
  assert.equal(r.updateWithPulls(...only).status, 1);
  r.tangledDown(false);
  assert.match(r.updateWithPulls(...only).out, /already has this tree/);
  const calls = r.calls();
  assert.equal(calls.length, 3);
  assert.ok(calls[0].includes(`--source-branch ${APP} --head ${r.rev(APP)}`), calls[0]);
  assert.match(calls[1], /^pull label \S+ major --remove=needs-you --remove=reviewed --remove=broken /);
  assert.match(calls[2], /^pull edit .*to v3\.0/);
  assert.notEqual(r.body(), v2);
});

test("a pull request without a branch is closed", (t) => {
  const r = setup(t);
  r.tags("app", "v1.0 v2.0");
  r.updateWithPulls("--only", "image-app");
  r.pulls({ state: "open", body: r.body() });
  r.calls();
  r.deleteBranch(APP);
  r.tags("app", "v1.0");
  assert.equal(r.updateWithPulls("--only", "image-app").status, 0);
  assert.match(r.calls().join(), /^pull close at:\/\/did:plc:x\/org\.tangled\.track\.ticket\/1 /);
});

test("labels say what kind of update it is, and only a new version drops the old ones", (t) => {
  const r = setup(t);
  const only = ["--only", "image-app"];
  r.labels("major");
  r.tags("app", "v1.0 v1.1");
  r.updateWithPulls(...only);
  assert.deepEqual(r.calls().map((c) => c.split(" ").slice(0, 2).join(" ")), ["pull create"], "a minor update gets none");

  // the same version on a newer main
  r.pulls({ state: "open", body: r.body() });
  r.write("other", "1");
  r.commit("main", "other");
  assert.equal(r.updateWithPulls(...only).status, 0);
  assert.deepEqual(r.calls().map((c) => c.split(" ")[1]), ["resubmit", "edit"]);

  // a major one
  r.pulls({ state: "open", body: r.body() });
  r.tags("app", "v1.0 v1.1 v2.0");
  r.updateWithPulls(...only);
  const calls = r.calls();
  assert.equal(calls.filter((c) => c.startsWith("label create ")).length, 4, "the missing ones are created");
  assert.ok(calls.some((c) => /^pull label \S+ major --remove=needs-you --remove=reviewed --remove=broken /.test(c)), calls.join("\n"));
});

test("a broken update is labelled, but labels that can't be listed don't hold it up", (t) => {
  const r = setup(t);
  r.nixError("error: attribute 'gone' missing");
  r.labels("broken", "major", "reviewed", "needs-you");
  r.updateWithPulls("--only", "pkg-tool");
  assert.match(r.calls().join("\n"), /^pull create [^]*\npull label \S+ broken /);

  const other = setup(t);
  other.tags("app", "v1.0 v2.0");
  other.brokenLabels();
  const res = other.updateWithPulls("--only", "image-app");
  assert.equal(res.status, 0);
  assert.match(res.out, /warn: no labels in this run/);
  assert.deepEqual(other.calls().map((c) => c.split(" ")[1]), ["create"]);
});

test("npm updates skip young and unreleased versions, and majors get their own branch", (t) => {
  const r = setup(t);
  r.write("updates.toml", JSON.stringify({ ...CONFIG, npm: { min_age_days: 3, projects: { app: "packages" } } }));
  r.write("packages/package.json", JSON.stringify({ dependencies: { a: "^1.0.0", b: "1.0.0" }, devDependencies: { c: "^1.0.0" } }));
  const locked = Object.fromEntries(["a", "b", "c"].map((n) => [`node_modules/${n}`, { version: "1.0.0" }]));
  r.write("packages/package-lock.json", JSON.stringify({ packages: locked }));
  r.write("packages/package.nix", '{\n  npmDepsHash = "sha256-old";\n}\n');
  r.commit("main", "npm project");
  r.npm("a", "1.2.0", { "1.0.0": 90, "1.1.0": 10, "1.2.0": 1, "1.2.0-rc.1": 20 });
  r.npm("b", "2.0.0", { "1.0.0": 90, "2.0.0": 10, "3.0.0": 5 });
  r.npm("c", "1.0.0", { "1.0.0": 90 });

  assert.equal(r.update("--kind", "npm").status, 0);
  assert.deepEqual(r.branches(), ["update/npm-app", "update/npm-app-major"]);
  const deps = (branch: string) => JSON.parse(r.show(branch, "packages/package.json"));
  assert.deepEqual(deps("update/npm-app"), { dependencies: { a: "^1.1.0", b: "1.0.0" }, devDependencies: { c: "^1.0.0" } });
  assert.deepEqual(deps("update/npm-app-major").dependencies, { a: "^1.0.0", b: "2.0.0" });
  assert.match(r.show("update/npm-app", "packages/package.nix"), /"sha256-new"/);
  assert.match(r.npmUpdate(), /--package-lock-only --ignore-scripts .*--before=/);
  assert.deepEqual(r.log("update/npm-app"), ["bot: chore(deps): update a to 1.1.0 in app"]);
});

test("a new digest of the same tag is an update", (t) => {
  const r = setup(t);
  r.write("modules/app.nix", `{\n  image = "example.org/app:v1.0@sha256:${"0".repeat(64)}";\n}\n`);
  r.commit("main", "pin digest");
  const res = r.update("--only", "image-app");
  assert.equal(res.status, 0, res.out);
  assert.match(r.show(APP, "modules/app.nix"), /app:v1\.0@sha256:(?!0{64})[0-9a-f]{64}"/);
});

test("a download that fails once doesn't fail the update", (t) => {
  const r = setup(t);
  r.write("updates.toml", JSON.stringify({ ...CONFIG, tack: {} }));
  r.mkdir(".tack");
  r.write(".tack/pins.toml", JSON.stringify({ inputs: { tools: { tool: {} } } }));
  r.write(".tack/pins.lock.json", '{"tool":{"rev":"rev0"}}');
  r.commit("main", "pins");
  r.state("channel", '{"tool":{"rev":"rev1"}}');
  r.state("tack-flaky", "");
  const res = r.update("--only", "tack-tools");
  assert.equal(res.status, 0, res.out);
  assert.match(res.out, /attempt 1 failed/);
  assert.match(r.show("update/tack-tools", ".tack/pins.lock.json"), /rev1/);
});

test("a package broken on Hydra is pushed without CI, and a patch for it is kept until Hydra recovers", (t) => {
  const r = setup(t);
  const BRANCH = "update/tack-pkgs";
  const channel = (rev: string) => r.state("channel", `{"nixpkgs":{"rev":"${rev}"}}`);
  const update = () => r.updateWithPulls("--only", "tack-pkgs");
  r.write("updates.toml", JSON.stringify({ ...CONFIG, tack: { hydra: { groups: ["pkgs"] } } }));
  r.mkdir(".tack");
  r.write(".tack/pins.toml", JSON.stringify({ inputs: { pkgs: { nixpkgs: {} } } }));
  r.write(".tack/pins.lock.json", '{"nixpkgs":{"rev":"rev0"}}');
  r.commit("main", "pins");

  channel("rev1");
  assert.equal(update().status, 0);
  assert.equal(r.pushed(), `refs/heads/${BRANCH} skip-ci`);
  assert.match(r.body(), /### Broken in nixpkgs[^]*`office-1\.2`[^]*Don't merge/);
  assert.match(r.calls().join("\n"), /pull label \S+ upstream /);
  r.pulls({ state: "open", body: r.body() });
  assert.match(update().out, /already has this tree/);
  assert.deepEqual(r.calls(), []);

  // the agent's patch
  const head = "c".repeat(40);
  r.state("pull-head", head);
  r.checkout(BRANCH);
  r.write(".tack/pins.lock.json", `{"nixpkgs":{"rev":"rev1","patched":{"patches":[{"source":"x","head":"${head}"}]}}}`);
  r.commit(BRANCH, `fix(deps): patch nixpkgs with NixOS/nixpkgs#7\n\nNixpkgs-Patch: nixpkgs #7 ${head}`);
  channel("rev2");
  assert.equal(update().status, 0);
  assert.match(r.show(BRANCH, ".tack/pins.lock.json"), /rev2.*nixpkgs\/pull\/7/);
  assert.equal(r.pushed(), `refs/heads/${BRANCH}`, "patched, so CI may build it");
  assert.equal(r.log(BRANCH).length, 2);
  assert.ok(!r.body().includes("Broken in nixpkgs"));

  // someone pushed to the pull request since it was checked
  r.state("pull-head", "d".repeat(40));
  channel("rev3");
  assert.match(update().out, /dropped nixpkgs#7: #7 is at dddd/);
  assert.equal(r.pushed(), `refs/heads/${BRANCH} skip-ci`);
  assert.equal(r.log(BRANCH).length, 1);

  // Hydra recovers without a new nixpkgs
  r.pulls({ state: "open", body: r.body() });
  r.state("cached", "");
  assert.equal(update().status, 0);
  assert.equal(r.pushed(), `refs/heads/${BRANCH}`);
  assert.ok(!r.body().includes("Broken in nixpkgs"));
});
