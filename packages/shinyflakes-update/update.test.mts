/** Runs the updater against a throwaway remote, with stubs for the tools that need the network. */

import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test, type TestContext } from "node:test";

const CONFIG = {
  bot: { name: "bot", email: "bot@example.org", base: "main", branch_prefix: "update/" },
  tack: { enabled: false },
  sources: { paths: ["packages"] },
  images: { paths: ["modules"] },
};

const STUBS = {
  // the config is JSON here, so parsing TOML needs no Nix
  "nix-instantiate": `while [ "$1" != s ]; do shift; done; printf %s "$2"`,
  skopeo: `for ref; do :; done
case " $* " in
  *" list-tags "*) name=$(basename "$ref"); printf '{"Tags":["%s"]}' "$(sed 's/ /","/g' "$STATE/tags-$name")" ;;
  *" --raw "*) echo '{"manifests":[{"platform":{"os":"linux","architecture":"amd64"}}]}' ;;
  *) echo '{}' ;;
esac`,
  "nix-update": `sed -i 's/version = "1"/version = "2"/' packages/tool.nix`,
  nix: `if [ -e "$STATE/nix-error" ]; then cat "$STATE/nix-error" >&2; exit 1; fi`,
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
    GIT_CONFIG_GLOBAL: join(dir, "gitconfig"),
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

  const tags = (name: string, list: string) => writeFileSync(join(state, `tags-${name}`), list);
  for (const name of ["app", "server", "ml"]) tags(name, "v1.0");
  return {
    tags,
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
    update: (...args: string[]) => {
      const script = join(import.meta.dirname, "update.mts");
      const res = spawnSync(process.execPath, [script, "--repo", clone, "--no-pulls", ...args], { env, encoding: "utf8" });
      return { status: res.status, out: res.stderr + res.stdout };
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
