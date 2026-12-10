import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  readlinkSync,
  realpathSync,
  renameSync,
  rmSync,
  statSync,
  symlinkSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { createServer } from "node:http";
import { dirname, join } from "node:path";
import { afterEach, beforeEach, mock, test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import {
  Catalog,
  agentMarkers,
  choose,
  deleteSession,
  filterCommand,
  postAction,
  jumpCommand,
  hidePicker,
  gitPreview,
  key,
  lastVisit,
  main,
  navigation,
  newSessionName,
  orderRows,
  paneIdentity,
  recordVisit,
  removeWorktree,
  resolveDestination,
  resurrectableSessions,
  selectedPane,
  sessionNames,
  sourceContext,
  taskRoot,
  toggleView,
} from "./main.ts";
import type { Pane, Row } from "./main.ts";

import { commands, run } from "./commands.ts";
import type {
  CommandOptions,
  CommandResult,
  LaunchOptions,
  RunningCommand,
} from "./commands.ts";
import { githubRepository, loadGithub, pullRequestPreview } from "./github.ts";
import {
  attention,
  attentionSummary,
  attentionText,
  renderRow,
  rowLabel,
  rowPreview,
  rowStatus,
} from "./presentation.ts";

const realCapture = commands.capture;
function pane(
  id = 1,
  cwd: string | null = null,
  extra: Partial<Pane> = {},
): Pane {
  return {
    id,
    is_plugin: false,
    tab_id: 10,
    tab_name: "work",
    title: "shell",
    exited: false,
    terminal_command: "fish",
    pane_cwd: cwd,
    is_selectable: true,
    is_floating: false,
    attention: { status: "Idle", seen: true, muted: null },
    ...extra,
  };
}

class FakeCLI {
  sessions = new Map<string, Pane[] | null>();
  resurrectable = new Set<string>();
  clients = new Map<string, number>();
  dirs: string[] = [];
  githubResponses: unknown[] = [];
  calls: string[][] = [];
  picks: ([string, string] | null)[] = [];
  headers: string[] = [];
  alreadyFocused = false;
  /** Pane the first client of a session has focused; others focus terminal_1. */
  focused = new Map<string, string>();
  launchHandler?: (args: string[], options: LaunchOptions) => RunningCommand;

  async capture(
    args: string[],
    options: CommandOptions = {},
  ): Promise<CommandResult> {
    this.calls.push([...args]);
    let code = 0,
      stdout = "",
      stderr = "";
    if (["git", "getconf"].includes(args[0])) return realCapture(args, options);
    if (args[0] === "zellij" && args[1] === "list-sessions") {
      stdout = this.sessions.size
        ? [...this.sessions.keys()]
            .map((name) =>
              args.includes("--short")
                ? name
                : `${name} [Created 1m ago] ${this.sessions.get(name) === null && this.resurrectable.has(name) ? "(EXITED - attach to resurrect)" : ""}`,
            )
            .join("\n") + "\n"
        : "";
      if (!this.sessions.size) {
        code = 1;
        stderr = "No active zellij sessions found.\n";
      }
    } else if (args[0] === "zellij" && args[1] === "kill-session") {
      const name = args.at(-1)!;
      assert.notEqual(this.sessions.get(name), null);
      this.sessions.set(name, null);
      this.resurrectable.add(name);
      this.clients.set(name, 0);
    } else if (args[0] === "zellij" && args[1] === "delete-session") {
      const name = args.at(-1)!;
      assert.ok(!args.includes("--force"));
      if (this.sessions.get(name) !== null) {
        code = 1;
        stderr = "Session is running";
      } else {
        this.sessions.delete(name);
        this.resurrectable.delete(name);
      }
    } else if (args[0] === "zellij") {
      const session = args[1].replace(/^--session=/, ""),
        action = args[3],
        attached = this.clients.get(session) ?? 0;
      // Like the fork: navigation needs exactly one client or an explicit --client-id.
      const navigates = [
        "focus-pane-id",
        "switch-session",
        "hide-floating-panes",
      ].includes(action);
      if (this.sessions.get(session) == null) {
        stderr = `Session '${session}' not found.`;
      } else if (navigates && !args.includes("--client-id") && attached !== 1) {
        code = 1;
        stderr = attached
          ? "Multiple interactive clients are attached; specify --client-id from list-clients"
          : "No interactive client is attached to this session";
      } else if (action === "list-panes") {
        if (this.sessions.get(session) == null) {
          code = 1;
          stderr = "Session not found";
        } else stdout = JSON.stringify(this.sessions.get(session));
      } else if (action === "list-clients") {
        stdout =
          "CLIENT_ID ZELLIJ_PANE_ID RUNNING_COMMAND\n" +
          Array.from(
            { length: this.clients.get(session) ?? 0 },
            (_, n) =>
              `${n} ${(n === 0 && this.focused.get(session)) || "terminal_1"} fish\n`,
          ).join("");
      } else if (action === "switch-session") {
        this.clients.set(
          session,
          Math.max(0, (this.clients.get(session) ?? 0) - 1),
        );
        this.clients.set(
          args.at(-1)!,
          (this.clients.get(args.at(-1)!) ?? 0) + 1,
        );
        if (this.resurrectable.delete(args.at(-1)!))
          this.sessions.set(args.at(-1)!, []);
      } else if (action === "hide-floating-panes") code = 2;
      else if (action === "focus-pane-id" && this.alreadyFocused) {
        code = 2;
        stderr = `Error: ${args[4]} is already focused`;
      } else
        assert.equal(
          action,
          "focus-pane-id",
          `Unexpected Zellij mutation: ${args}`,
        );
    } else if (args[0] === "gh") {
      assert.equal(options.timeout, 3000);
      assert.ok(args.includes("60s"));
      assert.ok(this.githubResponses.length, "Unexpected GitHub request");
      const response = this.githubResponses.shift();
      if (response === null) {
        code = 1;
        stderr = "fixture: auth/network failure";
      } else stdout = JSON.stringify(response);
    } else if (args[0] === "zoxide") stdout = this.dirs.join("\n");
    else if (["fzf", "vicinae"].includes(args[0])) {
      let choice = this.picks.shift();
      // Like fzf's execute binding: the action runs inside the open picker, which then reloads its rows.
      const listen = args.find((arg) => arg.startsWith("--listen="))?.slice(9);
      const actions = listen && existsSync(join(dirname(listen), "zs.sock"));
      const current = () =>
        actions
          ? readFileSync(join(dirname(listen), "rows"), "utf8")
          : options.input!;
      while (actions && choice && ["ctrl-d", "ctrl-x"].includes(choice[0])) {
        const [key, substring] = choice;
        const line = current()
          .split("\n")
          .find((l) => l.includes(substring));
        assert.ok(line, `No row matching ${substring}: ${current()}`);
        const socket = join(dirname(listen), "zs.sock");
        await postAction(socket, `${key}\n${line.split("\t")[0]}`);
        await postAction(socket, "wait");
        this.headers.push(
          readFileSync(join(dirname(listen), "label"), "utf8"),
        );
        choice = this.picks.shift();
      }
      if (!choice) code = 130;
      else {
        const [pressed, substring] = choice;
        const selected = current()
          .split("\n")
          .find((line) => line.includes(substring));
        assert.ok(selected, `No row matching ${substring}: ${options.input}`);
        stdout = (args[0] === "fzf" ? pressed + "\n" : "") + selected + "\n";
      }
    } else assert.fail(`Unexpected external command: ${args}`);
    return { code, stdout, stderr };
  }
  mutations(): string[][] {
    return this.calls.filter(
      (c) =>
        c[0] === "zellij" &&
        (["delete-session", "kill-session"].includes(c[1]) ||
          (c[2] === "action" &&
            !["list-panes", "list-clients"].includes(c[3]))),
    );
  }
}

let root: string,
  originalCwd: string,
  originalEnv: NodeJS.ProcessEnv,
  fake: FakeCLI;
beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "zs-tests-"));
  originalCwd = process.cwd();
  originalEnv = { ...process.env };
  for (const name of Object.keys(process.env)) delete process.env[name];
  Object.assign(process.env, {
    PATH: originalEnv.PATH,
    HOME: root,
    XDG_CACHE_HOME: join(root, "cache"),
    GIT_CONFIG_GLOBAL: "/dev/null",
    GIT_CONFIG_NOSYSTEM: "1",
  });
  process.chdir(root);
  fake = new FakeCLI();
  mock.method(commands, "capture", (args: string[], options?: CommandOptions) =>
    fake.capture(args, options),
  );
  mock.method(commands, "launch", (args: string[], options: LaunchOptions) => {
    assert.ok(fake.launchHandler, `Unexpected terminal launch: ${args}`);
    return fake.launchHandler(args, options);
  });
});
afterEach(() => {
  mock.restoreAll();
  process.chdir(originalCwd);
  for (const name of Object.keys(process.env)) delete process.env[name];
  Object.assign(process.env, originalEnv);
  rmSync(root, { recursive: true, force: true });
});
async function filterInput(
  input: string,
  query: string,
): Promise<CommandResult> {
  const path = join(root, "filter rows 'quoted'");
  writeFileSync(path, input);
  return realCapture([
    "bash",
    "--noprofile",
    "--norc",
    "-c",
    `FZF_QUERY=$1; ${filterCommand(path)}`,
    "zs-filter",
    query,
  ]);
}
async function git(path: string, ...args: string[]): Promise<string> {
  return (await run(["git", "-C", path, ...args]))!.trim();
}
async function repo(name = "repo with spaces"): Promise<string> {
  const path = join(root, name);
  mkdirSync(path, { recursive: true });
  await git(path, "init", "-b", "main");
  await git(
    path,
    "-c",
    "user.name=Fixture",
    "-c",
    "user.email=fixture@example.invalid",
    "commit",
    "--allow-empty",
    "-m",
    "fixture",
  );
  return path;
}
async function source(session = "source") {
  fake.sessions.set(session, [
    pane(9, root, { title: "zs", is_floating: true }),
  ]);
  fake.clients.set(session, 1);
  fake.focused.set(session, "terminal_9");
  Object.assign(process.env, {
    ZELLIJ_SESSION_NAME: session,
    ZELLIJ_PANE_ID: "9",
  });
  return (await sourceContext())!;
}
function target(session = "target with spaces", id = 2): Row {
  const p = pane(id, root);
  fake.sessions.set(session, [p]);
  fake.clients.set(session, 0);
  return {
    id: "target",
    label: "target",
    kind: "workspace",
    path: root,
    session,
    pane: id,
    identity: paneIdentity(p),
  };
}
function marker(extra: Record<string, unknown> = {}): string {
  const value = {
    pid: process.pid,
    cwd: root,
    status: "working",
    sessionId: "conversation-1",
    sessionFile: "/transcript",
    zellijSession: "target",
    zellijPaneId: "2",
    ...extra,
  };
  const directory = join(root, "cache", "pi-herd");
  mkdirSync(directory, { recursive: true });
  const file = join(directory, `${value.pid}.json`);
  writeFileSync(file, JSON.stringify(value));
  return file;
}

test("groups Git identity and multiple agents", async () => {
  const main = await repo(),
    other = await repo("other/repo with spaces"),
    tree = join(root, "worktree space");
  await git(main, "worktree", "add", "-b", "task/example", tree);
  fake.dirs = [tree, main, other];
  fake.sessions.set("project", [
    pane(1, tree, {
      terminal_command: "pi",
      program_status: [{ app: "pi" }],
      attention: { status: "Working", source: "ProgramStatus" },
    }),
    pane(2, tree, {
      terminal_command: "pi",
      program_status: [{ app: "pi" }],
      attention: { status: "NeedsYou", source: "ProgramStatus" },
    }),
  ]);
  const catalog = await new Catalog().discover();
  assert.equal(catalog.repos.size, 2);
  assert.equal(catalog.rows.filter((r) => r.kind === "agent").length, 2);
  const trees = catalog.rows.filter((r) => r.kind === "worktree");
  assert.equal(trees.length, 3);
  assert.equal(trees.find((r) => r.path === tree)!.branch, "task/example");
  assert.equal(await newSessionName(main), await newSessionName(other));
  assert.equal(
    catalog.rows.length,
    new Set(catalog.rows.map((r) => r.id)).size,
  );
  assert.deepEqual(fake.mutations(), []);
});

test("detached worktree and nested cwd", async () => {
  const main = await repo(),
    tree = join(root, "detached");
  await git(main, "worktree", "add", "--detach", tree);
  mkdirSync(join(tree, "nested"));
  const catalog = new Catalog();
  assert.equal(await catalog.locate(join(tree, "nested")), tree);
  assert.ok(catalog.locations.get(tree)!.branch.startsWith("detached "));
});

test("a renamed task branch keeps agent-task's saved session", async () => {
  const main = await repo("repo"),
    tree = join(root, "task"),
    other = join(root, "other");
  await git(main, "worktree", "add", "-b", "task/old-name", tree);
  await git(main, "worktree", "add", "-b", "task/other", other);
  await git(tree, "branch", "-m", "lucas/new-name");
  const state = join(main, ".git", "pi-task");
  mkdirSync(state);
  const save = (file: string, value: object) =>
    writeFileSync(join(state, file), JSON.stringify(value));
  save("a.json", { root: realpathSync(tree), session: "repo--task-old-name" });
  // Shared and repository-wide sessions must not be claimed by one checkout.
  save("b.json", { root: realpathSync(other), session: "elsewhere", shared: true });
  save("c.json", { root: realpathSync(other), session: "repo" });
  fake.dirs = [main];
  fake.sessions.set("repo--task-old-name", [pane(1, tree)]);
  const catalog = await new Catalog().discover();
  const row = catalog.rows.find((r) => r.path === realpathSync(tree))!;
  assert.deepEqual(row.sessions, ["repo--task-old-name"]);
  assert.equal(row.open, true);
  assert.ok(!catalog.rows.some((r) => r.kind === "session"));
  assert.equal(await newSessionName(tree), "repo--task-old-name");
  assert.equal(await newSessionName(other), "repo--task-other");
});

test("attention buckets take priority, with recency rather than rank inside each bucket", () => {
  const rows: Row[] = [0, 1, 2, 3, 4, 5, 6].map((rank) => ({
    id: String(rank),
    label: String(rank),
    kind: "agent",
    session: "fixture",
    pane: rank,
    rank,
  }));
  let now = Date.now() - 10000;
  mock.method(Date, "now", () => now);
  for (const row of [...rows].reverse()) {
    now += 100;
    recordVisit(row);
  }
  const before = JSON.stringify(rows);
  assert.deepEqual(
    orderRows(rows).map((r) => r.rank),
    [5, 6, 4, 0, 1, 2, 3],
  );
  assert.equal(JSON.stringify(rows), before);
});

test("seen/muted results and Pi fallback never become unread through sorting", () => {
  const states = [
    { status: "Done", seen: true },
    { status: "Failed", seen: true },
    { status: "NeedsYou", muted: "Pane" },
    { status: "Done", seen: false },
    { status: "Idle" },
  ];
  const rows: Row[] = states.map((native, i) => {
    const activity = attention(
      { attention: native },
      i === 4 ? { status: "waiting" } : undefined,
    );
    return {
      id: String(i),
      label: attentionText(activity),
      kind: "agent",
      session: "fixture",
      pane: i,
      rank: activity.rank,
      activity,
    };
  });
  recordVisit(rows[0]);
  assert.deepEqual(
    orderRows(rows).map((r) => r.id),
    ["4", "3", "0", "1", "2"],
  );
  assert.match(rowStatus(rows[4]), /seen unknown/);
  assert.equal(states[0].seen, true);
});

test("repo/worktree/agent groups stay intact while priority and visits propagate upwards", async () => {
  const a = await repo("a"),
    b = await repo("b"),
    z = await repo("z"),
    tree = join(root, "urgent");
  await git(z, "worktree", "add", "-b", "urgent", tree);
  fake.dirs = [a, b, z, tree];
  const work = await newSessionName(tree);
  fake.sessions.set(work, [
    pane(1, tree, {
      program_status: [{ app: "pi" }],
      attention: { status: "NeedsYou" },
    }),
    pane(2, tree, {
      program_status: [{ app: "pi" }],
      attention: { status: "Failed", seen: false },
    }),
  ]);
  let now = Date.now() - 10000;
  mock.method(Date, "now", () => now);
  recordVisit({ id: "b", label: "b", path: b });
  now += 100;
  recordVisit({
    id: "agent",
    label: "agent",
    path: tree,
    session: work,
    pane: 2,
  });
  now += 100;
  recordVisit({ id: "z", label: "z", path: z });
  const catalog = await new Catalog().discover(),
    rows = catalog.rows;
  assert.deepEqual(
    rows.filter((r) => r.kind === "repo").map((r) => r.path),
    [z, b, a],
  );
  const common = rows[0].repo;
  const group = rows.filter((r) => r.repo === common);
  assert.deepEqual(rows.slice(0, group.length), group);
  assert.deepEqual(
    group.filter((r) => r.kind === "worktree").map((r) => r.path),
    [tree, z],
  );
  assert.deepEqual(
    group.filter((r) => r.kind === "agent").map((r) => r.pane),
    [2, 1],
  );
  assert.deepEqual(fake.mutations(), []);
});

test("unmapped sessions inherit attention and directories participate in recency ordering", () => {
  const rows: Row[] = [
    { id: "cold", kind: "directory", label: "cold", path: join(root, "cold") },
    {
      id: "recent",
      kind: "directory",
      label: "recent",
      path: join(root, "recent"),
    },
    { id: "session", kind: "session", label: "session", session: "unmapped" },
    {
      id: "agent",
      kind: "agent",
      label: "agent",
      session: "unmapped",
      pane: 1,
      rank: 4,
    },
  ];
  recordVisit(rows[1]);
  assert.deepEqual(
    orderRows(rows).map((r) => r.id),
    ["session", "agent", "recent", "cold"],
  );
  assert.deepEqual(
    orderRows([rows[1], rows[0]]).map((r) => r.id),
    ["recent", "cold"],
  );
  assert.deepEqual(
    orderRows([
      { id: "first", label: "z", rank: 0 },
      { id: "second", label: "a", rank: 3 },
    ]).map((r) => r.id),
    ["first", "second"],
  );
});

test("visit files contain only private timestamp markers and use the default cache fallback", () => {
  delete process.env.XDG_CACHE_HOME;
  const row: Row = {
    id: "private",
    kind: "agent",
    label: "secret title",
    path: root,
    session: "secret session",
    pane: 1,
  };
  recordVisit(row);
  const directory = join(root, ".cache", "zs", "visits");
  const files = readdirSync(directory);
  assert.equal(files.length, 3);
  assert.equal(statSync(directory).mode & 0o777, 0o700);
  for (const file of files) {
    assert.match(file, /^[a-f0-9]{16}$/);
    assert.equal(statSync(join(directory, file)).mode & 0o777, 0o600);
    assert.equal(readFileSync(join(directory, file), "utf8"), "");
  }
  assert.ok(lastVisit(row) > 0);
  assert.ok(lastVisit({ ...row, kind: "worktree" }) > 0);
  assert.ok(lastVisit({ ...row, kind: "session" }) > 0);
  recordVisit(row);
  assert.equal(readdirSync(directory).length, 3);
});

test("independent picker processes preserve visits to different destinations", async () => {
  const rows: Row[] = ["one", "two"].map((name) => ({
    id: name,
    label: name,
    kind: "directory",
    path: join(root, name),
  }));
  const module = fileURLToPath(new URL("main.ts", import.meta.url));
  const results = await Promise.all(
    rows.map((row) =>
      realCapture([
        process.execPath,
        "--experimental-strip-types",
        "--input-type=module",
        "-e",
        `import { recordVisit } from ${JSON.stringify(module)}; recordVisit(${JSON.stringify(row)});`,
      ]),
    ),
  );
  for (const result of results) assert.equal(result.code, 0, result.stderr);
  for (const row of rows) assert.ok(lastVisit(row) > 0);
});

test("missing/future/symlink visit entries are ignored without touching their targets", () => {
  const row: Row = { id: "test", label: "test", kind: "directory", path: root };
  assert.equal(lastVisit(row), 0);
  const directory = join(root, "cache", "zs", "visits"),
    entry = join(directory, key("checkout", root));
  mkdirSync(directory, { recursive: true });
  writeFileSync(entry, "");
  const future = new Date(Date.now() + 86400000);
  utimesSync(entry, future, future);
  assert.equal(lastVisit(row), 0);
  rmSync(entry);
  const sentinel = join(root, "keep");
  writeFileSync(sentinel, "do not touch");
  symlinkSync(sentinel, entry);
  const errors = mock.method(console, "error", () => {});
  assert.equal(lastVisit(row), 0);
  recordVisit(row);
  assert.equal(readFileSync(sentinel, "utf8"), "do not touch");
  assert.equal(errors.mock.calls.length, 1);
});

test("only successful navigation records visits, not rejected destinations", async () => {
  const origin = await source(),
    row = target();
  fake.sessions.get(row.session!)![0].terminal_command = "changed";
  await assert.rejects(navigation(row, origin), /changed or closed/);
  assert.equal(lastVisit(row), 0);
  fake.sessions.get(row.session!)![0].terminal_command = "fish";
  mock.method(
    commands,
    "capture",
    (args: string[], options?: CommandOptions) => {
      if (args.includes("switch-session")) assert.equal(lastVisit(row), 0);
      return fake.capture(args, options);
    },
  );
  await navigation(row, origin);
  assert.ok(lastVisit(row) > 0);
  assert.ok(lastVisit({ ...row, kind: "worktree" }) > 0);
});

test("new terminal without an explicit pane records arrival before the terminal exits", async () => {
  const row: Row = { id: "new", label: "new", kind: "directory", path: root };
  const destination = await newSessionName(root);
  let waited = false;
  fake.launchHandler = () => {
    assert.equal(lastVisit(row), 0);
    fake.sessions.set(destination, [pane(1, root)]);
    fake.clients.set(destination, 1);
    return {
      poll: () => undefined,
      wait: async () => {
        waited = true;
        assert.ok(lastVisit(row) > 0);
        return { code: 0 };
      },
      release: () => {},
    };
  };
  await navigation(row, null);
  assert.ok(waited);
});

test("unwritable visit cache warns without turning successful navigation into a failure", async () => {
  const origin = await source(),
    row = target();
  const blocked = join(root, "not-a-directory");
  writeFileSync(blocked, "keep");
  process.env.XDG_CACHE_HOME = blocked;
  const errors = mock.method(console, "error", () => {});
  await navigation(row, origin);
  assert.equal(errors.mock.calls.length, 1);
  assert.match(
    String(errors.mock.calls[0].arguments[0]),
    /navigation succeeded/,
  );
  assert.equal(readFileSync(blocked, "utf8"), "keep");
});

test("native seen and muted attention are not unread", () => {
  for (const status of ["Done", "done", "Failed", "NewOutput"]) {
    const activity = attention({ attention: { status, seen: true } });
    assert.equal(activity.rank, 0);
    assert.doesNotMatch(attentionText(activity), /unread/);
  }
  const activity = attention({
    attention: { status: "NeedsYou", muted: "Pane" },
  });
  assert.equal(activity.rank, 0);
  assert.match(attentionText(activity), /muted/);
  assert.match(
    attentionText(attention({ attention: { status: "Done", seen: false } })),
    /unread/,
  );
});

test("raw done does not override acknowledged native state", () => {
  const activity = attention(
    pane(1, null, { program_status: [{ app: "pi", state: "Done" }] }),
    { status: "working" },
  );
  assert.equal(activity.rank, 0);
  assert.doesNotMatch(attentionText(activity), /unread|working/);
});

test("fallback has no seen claim", () => {
  const activity = attention(pane(), { status: "waiting" });
  assert.equal(activity.rank, 6);
  assert.match(attentionText(activity), /Pi waiting · seen unknown/);
  assert.doesNotMatch(attentionText(activity), /unread/);
  assert.match(attentionText(attention({}, { status: "idle" })), /Pi idle/);
});

test("compact status preserves literal provenance text supplied by an agent", () => {
  const activity = attention(pane(), { status: "waiting · Zellij" });
  assert.equal(
    attentionText(activity, true),
    "○ idle | Pi waiting · Zellij · seen unknown",
  );
  assert.equal(
    attentionText(activity),
    "○ idle · Zellij | Pi waiting · Zellij · seen unknown",
  );
});

test("live marker pins checkout and conversation identity is revalidated", async () => {
  const path = await repo(),
    file = marker({ taskRoot: path });
  fake.sessions.set("target", [pane(2, root, { terminal_command: "pi" })]);
  const agent = (await new Catalog().discover()).rows.find(
    (r) => r.kind === "agent",
  )!;
  assert.equal(agent.path, path);
  await selectedPane(agent);
  const saved = JSON.parse(readFileSync(file, "utf8"));
  saved.sessionId = "conversation-2";
  writeFileSync(file, JSON.stringify(saved));
  await assert.rejects(selectedPane(agent), /identity changed/);
});

test("stale, malformed and mismatched markers are ignored", async () => {
  const file = marker();
  utimesSync(file, 1, 1);
  assert.deepEqual(await agentMarkers(), []);
  writeFileSync(file, "{broken");
  assert.deepEqual(await agentMarkers(), []);
  writeFileSync(file, JSON.stringify({ pid: process.pid + 1 }));
  assert.deepEqual(await agentMarkers(), []);
});

test("mixed mapped/unmapped session keeps both targets", async () => {
  const path = await repo();
  fake.sessions.set("mixed", [pane(1, path), pane(2, null, { tab_id: 11 })]);
  const rows = (await new Catalog().discover()).rows;
  assert.deepEqual(
    new Set(rows.filter((r) => r.pane !== undefined).map((r) => r.pane)),
    new Set([1, 2]),
  );
});

test("labels sanitize controls without changing identity", () => {
  const row = new Catalog().addRow("session", {
    label: "bad\x1b]title\n\t\u202e",
    session: "space and 'quote'",
  });
  assert.doesNotMatch(rowLabel(row), /[\x1b\n\t\u202e]/);
  assert.equal(row.session, "space and 'quote'");
});

test("task launch path is not a title", () => {
  const p = pane(1, null, {
    terminal_command:
      "env PI_TASK_ROOT=/a path/repo's checkout PI_TASK_REVIEW_STATE=/state pi",
  });
  assert.equal(taskRoot(p), "/a path/repo's checkout");
  assert.equal(taskRoot(pane(1, null, { title: "PI_TASK_ROOT=/wrong" })), null);
  const unset = pane(1, null, {
    terminal_command:
      "env -u PI_SESSION_ID -u PI_SESSION_FILE PI_TASK_ROOT=/task PI_TASK_REVIEW_STATE=/state pi",
  });
  assert.equal(taskRoot(unset), "/task");
});

test("same-session exact focus and idempotent cleanup", async () => {
  const origin = await source(),
    p = pane(2, root);
  fake.sessions.get("source")!.push(p);
  await navigation(
    {
      id: "p2",
      label: "p2",
      session: "source",
      pane: 2,
      identity: paneIdentity(p),
    },
    origin,
  );
  assert.deepEqual(fake.mutations().at(-1), [
    "zellij",
    "--session=source",
    "action",
    "focus-pane-id",
    "terminal_2",
  ]);
  await hidePicker(origin);
  assert.equal(
    fake.mutations().filter((c) => c.includes("hide-floating-panes")).length,
    1,
  );
});

test("cross-session focus uses exact name and hides only source", async () => {
  const origin = await source(),
    row = target("target ' $(false) with spaces");
  await navigation(row, origin);
  assert.deepEqual(fake.mutations().at(-1), [
    "zellij",
    "--session=source",
    "action",
    "switch-session",
    "--pane-id",
    "terminal_2",
    "--",
    row.session,
  ]);
  assert.equal(fake.mutations()[0].at(-1), "10");
  await hidePicker(origin);
  assert.equal(fake.mutations().length, 2);
});

test("switching to an attached session neither rejects clients nor forces pane focus", async () => {
  const origin = await source(),
    targetRow = target();
  const row: Row = {
    id: "session",
    label: "session",
    kind: "session",
    session: targetRow.session,
  };
  fake.clients.set(row.session!, 2);
  await navigation(row, origin);
  assert.deepEqual(fake.mutations().at(-1), [
    "zellij",
    "--session=source",
    "action",
    "switch-session",
    "--",
    row.session,
  ]);
  assert.equal(fake.clients.get(row.session!), 3);
  assert.ok(!fake.calls.some((c) => c.includes("list-clients") && c.includes(`--session=${row.session}`)));
});

test("navigation with 2 source clients targets the picker's own client", async () => {
  await source();
  fake.clients.set("source", 2);
  const origin = await sourceContext();
  await navigation(target(), origin);
  for (const verb of ["switch-session", "hide-floating-panes"]) {
    const call = fake.mutations().find((c) => c.includes(verb))!;
    assert.deepEqual(call.slice(call.indexOf("--client-id"), call.indexOf("--client-id") + 2), ["--client-id", "0"]);
  }
});

test("navigation with 0 source clients reports Zellij's refusal", async () => {
  await source();
  fake.clients.set("source", 0);
  const origin = await sourceContext();
  await assert.rejects(navigation(target(), origin), /No interactive client/);
});

test("source context still requires the caller pane to exist", async () => {
  await source();
  process.env.ZELLIJ_PANE_ID = "missing";
  await assert.rejects(sourceContext(), /caller pane/);
  assert.deepEqual(fake.mutations(), []);
});

for (const dmenu of [false, true]) {
  test(`plain ${dmenu ? "desktop" : "terminal"} attach allows existing clients without forcing focus`, async () => {
    const targetRow = target();
    const row: Row = {
      id: "session",
      label: "session",
      kind: "session",
      session: targetRow.session,
    };
    fake.clients.set(row.session!, 2);
    fake.sessions.set("another attached session", [pane(7)]);
    fake.clients.set("another attached session", 2);
    fake.launchHandler = (args, options) => {
      assert.deepEqual(args, [
        ...(dmenu ? ["kitty", "--directory", root] : []),
        "zellij",
        "attach",
        row.session,
      ]);
      assert.equal(options.detached, dmenu);
      fake.clients.set(row.session!, 3);
      return {
        poll: () => undefined,
        wait: async () => ({ code: 0 }),
        release: () => {},
      };
    };
    await navigation(row, null, dmenu);
    assert.deepEqual(fake.mutations(), []);
    assert.ok(lastVisit(row) > 0);
  });
}

test("a terminal attach that fails after attaching waits for Zellij instead of orphaning it", async () => {
  const row = target();
  let waited = false;
  fake.launchHandler = () => {
    // Two clients arrive at once, so ours is ambiguous and the fork refuses focus.
    fake.clients.set(row.session!, 2);
    return {
      poll: () => undefined,
      wait: async () => {
        waited = true;
        return { code: 0 };
      },
      release: () => {},
    };
  };
  await assert.rejects(navigation(row, null, false), /Multiple interactive clients/);
  assert.ok(waited);
});

test("attaching to a pane that already has focus still succeeds", async () => {
  const row = target();
  fake.alreadyFocused = true;
  fake.launchHandler = () => {
    fake.clients.set(row.session!, 1);
    return {
      poll: () => undefined,
      wait: async () => ({ code: 0 }),
      release: () => {},
    };
  };
  await navigation(row, null, true);
  assert.ok(lastVisit(row) > 0);
});

for (const fails of [false, true]) {
  test(`existing clients cannot signal arrival before the new terminal ${fails ? "fails" : "attaches"}`, async () => {
    const row = target();
    fake.clients.set(row.session!, 1);
    let launched = false,
      inspections = 0,
      released = false;
    fake.launchHandler = () => {
      launched = true;
      return {
        poll: () => (fails && inspections > 0 ? { code: 1 } : undefined),
        wait: async () => ({ code: 0 }),
        release: () => {
          released = true;
        },
      };
    };
    mock.method(
      commands,
      "capture",
      (args: string[], options?: CommandOptions) => {
        if (launched && args.includes("list-clients")) {
          assert.equal(lastVisit(row), 0);
          assert.deepEqual(fake.mutations(), []);
          if (++inspections === 2 && !fails) fake.clients.set(row.session!, 2);
        }
        return fake.capture(args, options);
      },
    );
    if (fails) {
      await assert.rejects(navigation(row, null, true), /Terminal exited/);
      assert.equal(lastVisit(row), 0);
      assert.deepEqual(fake.mutations(), []);
    } else {
      await navigation(row, null, true);
      assert.equal(inspections, 2);
      assert.ok(lastVisit(row) > 0);
      assert.ok(fake.mutations().at(-1)!.includes("focus-pane-id"));
    }
    assert.ok(released);
  });
}

test("closed or changed pane never creates a phantom session", async () => {
  const row = target();
  fake.sessions.get(row.session!)![0].terminal_command = "different";
  await assert.rejects(selectedPane(row), /changed or closed/);
  fake.sessions.set(row.session!, null);
  fake.resurrectable.add(row.session!);
  await assert.rejects(navigation(row, null), /implicit creation/);
  assert.deepEqual(fake.mutations(), []);
});

test("native saved-session classification keeps exact names and ignores live or malformed markers", async () => {
  const saved = "saved ' $(false) with spaces";
  fake.sessions.set(saved, null);
  fake.resurrectable.add(saved);
  fake.sessions.set("unreachable", null);
  fake.sessions.set("live [Created 1m ago] (EXITED - attach to resurrect)", []);
  assert.deepEqual(await resurrectableSessions(), new Set([saved]));
  mock.method(commands, "capture", async () => ({
    code: 0,
    stdout: "unknown (EXITED - attach to resurrect)\n",
    stderr: "",
  }));
  assert.deepEqual(await resurrectableSessions(), new Set());
  mock.method(commands, "capture", async () => ({
    code: 1,
    stdout: "",
    stderr: "permission denied",
  }));
  assert.deepEqual(await resurrectableSessions(), new Set());
});

test("Enter on a saved session resurrects directly without reapplying a layout or targeting an old pane", async () => {
  await source();
  const name = "saved ' $(false) with spaces";
  fake.sessions.set(name, null);
  fake.resurrectable.add(name);
  fake.picks = [["", "resurrectable"]];
  await main([]);
  assert.deepEqual(fake.mutations().at(-1), [
    "zellij",
    "--session=source",
    "action",
    "switch-session",
    "--",
    name,
  ]);
  assert.equal(fake.calls.filter((c) => c[0] === "fzf").length, 1);
  assert.ok(
    !fake.calls.some(
      (c) => c[1] === `--session=${name}` && c.includes("list-clients"),
    ),
  );
  assert.ok(
    lastVisit({
      id: key("session", undefined, name, undefined),
      label: name,
      kind: "session",
      session: name,
    }) > 0,
  );
});

for (const dmenu of [false, true]) {
  test(`saved session ${dmenu ? "desktop" : "terminal"} launch uses native attach without forcing commands`, async () => {
    const name = "saved session",
      row: Row = { id: "saved", label: name, kind: "session", session: name };
    fake.sessions.set(name, null);
    fake.resurrectable.add(name);
    fake.launchHandler = (args, options) => {
      const prefix = dmenu ? ["kitty", "--directory", root] : [];
      assert.deepEqual(args, [...prefix, "zellij", "attach", name]);
      assert.equal(options.env.ZELLIJ_SESSION_NAME, undefined);
      fake.sessions.set(name, []);
      fake.clients.set(name, 1);
      return {
        poll: () => undefined,
        wait: async () => ({ code: 0 }),
        release: () => {},
      };
    };
    await navigation(row, null, dmenu);
    assert.ok(lastVisit(row) > 0);
    assert.deepEqual(fake.mutations(), []);
  });
}

test("a stale resurrectable label never authorizes restoring an unreachable session", async () => {
  const origin = await source();
  fake.sessions.set("unavailable", null);
  await assert.rejects(
    navigation(
      {
        id: "saved",
        label: "saved",
        status: "resurrectable",
        kind: "session",
        session: "unavailable",
      },
      origin,
    ),
    /not confirmed as resurrectable/,
  );
  assert.deepEqual(fake.mutations(), []);
});

for (const change of ["disappeared", "restarted"]) {
  test(`resurrection refuses a saved session that ${change} during preflight`, async () => {
    const origin = await source();
    fake.sessions.set("saved", null);
    fake.resurrectable.add("saved");
    let inspections = 0;
    mock.method(
      commands,
      "capture",
      (args: string[], options?: CommandOptions) => {
        if (
          args[1] === "--session=saved" &&
          args.includes("list-panes") &&
          ++inspections === 2
        ) {
          fake.resurrectable.delete("saved");
          if (change === "disappeared") fake.sessions.delete("saved");
          else {
            fake.sessions.set("saved", []);
            fake.clients.set("saved", 1);
          }
        }
        return fake.capture(args, options);
      },
    );
    await assert.rejects(
      navigation(
        { id: "saved", label: "saved", kind: "session", session: "saved" },
        origin,
      ),
      /changed or disappeared/,
    );
    assert.deepEqual(fake.mutations(), []);
  });
}

test("new session uses a readable directory name and the Pi-starting project layout", async () => {
  const origin = await source();
  await navigation(
    { id: "directory", label: "directory", kind: "directory", path: root },
    origin,
  );
  const command = fake.mutations().at(-1)!;
  assert.equal(command.at(-1), await newSessionName(root));
  assert.ok(command.includes(root));
  assert.equal(command[command.indexOf("--layout") + 1], "project");
  assert.ok(!command.includes("--layout-string"));
});

test("new-session collision refused", async () => {
  fake.sessions.set(await newSessionName(root), null);
  await assert.rejects(
    navigation({ id: "dir", label: "dir", path: root }, null),
    /already uses/,
  );
  assert.deepEqual(fake.mutations(), []);
});

test("Enter on a linked branch restores its exact-name saved session rather than creating another", async () => {
  await source();
  const path = await repo("app"),
    linked = join(root, "linked");
  await git(path, "worktree", "add", "-b", "task/fix-picker", linked);
  fake.dirs = [linked];
  const name = await newSessionName(linked);
  fake.sessions.set(name, null);
  fake.resurrectable.add(name);
  fake.picks = [["", "⎇ task/fix-picker"]];
  await main([]);
  assert.deepEqual(fake.mutations().at(-1), [
    "zellij",
    "--session=source",
    "action",
    "switch-session",
    "--",
    name,
  ]);
  assert.equal(fake.calls.filter((c) => c[0] === "fzf").length, 1);
  assert.ok(!fake.mutations().at(-1)!.includes("--layout"));
  assert.ok(
    lastVisit({
      id: key("worktree", linked, undefined, undefined),
      label: "branch",
      kind: "worktree",
      path: linked,
    }) > 0,
  );
});

test("main checkout restores its saved repository-name session", async () => {
  await source();
  const path = await repo("app");
  fake.dirs = [path];
  fake.sessions.set("app", null);
  fake.resurrectable.add("app");
  fake.picks = [["", "⎇ main"]];
  await main([]);
  assert.deepEqual(fake.mutations().at(-1), [
    "zellij",
    "--session=source",
    "action",
    "switch-session",
    "--",
    "app",
  ]);
});

for (const dmenu of [false, true]) {
  test(`saved branch ${dmenu ? "desktop" : "terminal"} launch uses attach, not a fresh project layout`, async () => {
    const path = await repo("app"),
      linked = join(root, "linked");
    await git(path, "worktree", "add", "-b", "task/recover", linked);
    const catalog = new Catalog();
    await catalog.locate(linked);
    catalog.buildRows();
    const row = catalog.rows.find(
      (r) => r.kind === "worktree" && r.path === linked,
    )!;
    const name = await newSessionName(linked);
    fake.sessions.set(name, null);
    fake.resurrectable.add(name);
    fake.launchHandler = (args, options) => {
      const prefix = dmenu ? ["kitty", "--directory", linked] : [];
      assert.deepEqual(args, [...prefix, "zellij", "attach", name]);
      assert.equal(options.cwd, linked);
      fake.sessions.set(name, []);
      fake.clients.set(name, 1);
      return {
        poll: () => undefined,
        wait: async () => ({ code: 0 }),
        release: () => {},
      };
    };
    await navigation(row, null, dmenu);
    assert.ok(lastVisit(row) > 0);
  });
}

test("a saved name shared by two branches refuses to resurrect either checkout", async () => {
  const path = await repo("app"),
    first = join(root, "first"),
    second = join(root, "second");
  await git(path, "worktree", "add", "-b", "task/fix", first);
  await git(path, "worktree", "add", "-b", "task-fix", second);
  const catalog = new Catalog();
  await catalog.locate(second);
  catalog.buildRows();
  const row = catalog.rows.find(
    (r) => r.kind === "worktree" && r.path === second,
  )!;
  const name = await newSessionName(second);
  fake.sessions.set(name, null);
  fake.resurrectable.add(name);
  await assert.rejects(navigation(row, null), /ambiguous/);
  assert.deepEqual(fake.mutations(), []);
});

for (const otherKind of ["repository", "directory"]) {
  for (const live of [false, true]) {
    test(`${live ? "live" : "saved"} names shared with another ${otherKind} are never inferred during navigation`, async () => {
      const first = await repo("one/app");
      const second =
        otherKind === "repository"
          ? await repo("two/app")
          : join(root, "two/app");
      mkdirSync(second, { recursive: true });
      fake.dirs = [first, second];
      fake.sessions.set("app", live ? [pane(1, first)] : null);
      if (!live) fake.resurrectable.add("app");
      const catalog = await new Catalog().discover();
      const rows = catalog.rows.filter(
        (r) => r.kind === "worktree" || r.kind === "directory",
      );
      for (const row of rows.filter(
        (r) => r.path === first || r.path === second,
      )) {
        assert.equal(row.savedSession, undefined);
        assert.deepEqual(row.sessions, []);
        assert.equal(row.open, false);
        await assert.rejects(navigation(row, null), /ambiguous/);
        await assert.rejects(
          deleteSession(catalog, row),
          /No existing session/,
        );
        assert.equal(lastVisit(row), 0);
      }
      assert.ok(
        catalog.rows.some((r) => r.kind === "session" && r.session === "app"),
      );
      assert.deepEqual(fake.mutations(), []);
    });
  }
}

test("a new commit in a worktree does not block navigating to it", async () => {
  const path = await repo("app"),
    linked = join(root, "linked");
  await git(path, "worktree", "add", "-b", "task/commit", linked);
  const catalog = new Catalog();
  await catalog.locate(linked);
  catalog.buildRows();
  const row = catalog.rows.find(
    (r) => r.kind === "worktree" && r.path === linked,
  )!;
  await git(linked, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "--allow-empty", "-m", "agent commit");
  assert.equal((await resolveDestination(row)).kind, "create");
});

test("saved branch name with changed checkout or unverified session remains a collision", async () => {
  const path = await repo("app"),
    linked = join(root, "linked");
  await git(path, "worktree", "add", "-b", "task/recover", linked);
  const catalog = new Catalog();
  await catalog.locate(linked);
  catalog.buildRows();
  const row = catalog.rows.find(
    (r) => r.kind === "worktree" && r.path === linked,
  )!;
  const name = await newSessionName(linked);
  fake.sessions.set(name, null);
  await assert.rejects(navigation(row, null), /already uses/);
  fake.resurrectable.add(name);
  await git(linked, "checkout", "-b", "task/other");
  await assert.rejects(navigation(row, null), /Checkout changed/);
  assert.deepEqual(fake.mutations(), []);
});

test("saved branch that becomes live during preflight does not switch", async () => {
  const origin = await source(),
    path = await repo("app"),
    linked = join(root, "linked");
  await git(path, "worktree", "add", "-b", "task/recover", linked);
  const catalog = new Catalog();
  await catalog.locate(linked);
  catalog.buildRows();
  const row = catalog.rows.find(
    (r) => r.kind === "worktree" && r.path === linked,
  )!;
  const name = await newSessionName(linked);
  fake.sessions.set(name, null);
  fake.resurrectable.add(name);
  let inspections = 0;
  mock.method(
    commands,
    "capture",
    (args: string[], options?: CommandOptions) => {
      if (
        args[1] === `--session=${name}` &&
        args.includes("list-panes") &&
        ++inspections === 2
      ) {
        fake.resurrectable.delete(name);
        fake.sessions.set(name, []);
        fake.clients.set(name, 1);
      }
      return fake.capture(args, options);
    },
  );
  await assert.rejects(navigation(row, origin), /changed or disappeared/);
  assert.deepEqual(fake.mutations(), []);
});

test("main, linked and detached worktrees get readable role-aware names", async () => {
  const path = await repo("shinyflakes"),
    linked = join(root, "linked"),
    detached = join(root, "detached-checkout");
  await git(path, "worktree", "add", "-b", "task/fix-picker", linked);
  await git(path, "worktree", "add", "--detach", detached);
  assert.equal(await newSessionName(path), "shinyflakes");
  assert.equal(await newSessionName(linked), "shinyflakes--task-fix-picker");
  assert.equal(
    await newSessionName(detached),
    "shinyflakes--detached-checkout",
  );
  await git(path, "checkout", "-b", "feature/on-primary");
  assert.equal(await newSessionName(path), "shinyflakes");
});

test("bare repositories do not mistake their first linked worktree for the main checkout", async () => {
  const path = await repo("origin"),
    bare = join(root, "project.git"),
    linked = join(root, "checkout");
  await git(root, "clone", "--bare", path, bare);
  await git(bare, "worktree", "add", "-b", "task/bare", linked);
  assert.equal(await newSessionName(linked), "project--task-bare");
});

test("readable-name collisions never attach a different worktree", async () => {
  const path = await repo("app"),
    first = join(root, "first"),
    second = join(root, "second");
  await git(path, "worktree", "add", "-b", "task/fix", first);
  await git(path, "worktree", "add", "-b", "task-fix", second);
  const name = await newSessionName(first);
  assert.equal(await newSessionName(second), name);
  fake.sessions.set(name, [pane(1, first)]);
  await assert.rejects(
    navigation(
      { id: "second", label: "second", kind: "worktree", path: second },
      null,
    ),
    /already uses/,
  );
  assert.deepEqual(fake.mutations(), []);
});

test("long readable session names retain both components within the socket name budget", async () => {
  const path = await repo("repository" + "x".repeat(50)),
    linked = join(root, "linked");
  await git(path, "worktree", "add", "-b", "task/" + "y".repeat(70), linked);
  assert.equal((await newSessionName(path)).length, 40);
  const name = await newSessionName(linked);
  assert.match(name, /^repositoryx+--task-y+$/);
  assert.equal(name.length, 53);
});

for (const dmenu of [false, true]) {
  test(`new linked-worktree ${dmenu ? "desktop" : "terminal"} launch uses project`, async () => {
    const path = await repo("app"),
      linked = join(root, "linked");
    await git(path, "worktree", "add", "-b", "task/ui", linked);
    fake.launchHandler = (args, options) => {
      const prefix = dmenu ? ["kitty", "--directory", linked] : [];
      assert.deepEqual(args, [
        ...prefix,
        "zellij",
        "--session=app--task-ui",
        "--new-session-with-layout",
        "project",
      ]);
      assert.equal(options.cwd, linked);
      fake.sessions.set("app--task-ui", [pane(1, linked)]);
      fake.clients.set("app--task-ui", 1);
      return {
        poll: () => undefined,
        wait: async () => {
          assert.equal(dmenu, false);
          return { code: 0 };
        },
        release: () => {},
      };
    };
    await navigation(
      { id: "linked", label: "linked", kind: "worktree", path: linked },
      null,
      dmenu,
    );
  });
}

test("reusing an existing hashed session does not rename it or reapply project", async () => {
  const origin = await source(),
    row = target("existing-deadbeef0123");
  await navigation(row, origin);
  const command = fake.mutations().at(-1)!;
  assert.equal(command.at(-1), "existing-deadbeef0123");
  assert.ok(
    !command.includes("--layout") &&
      !command.includes("--new-session-with-layout"),
  );
});

test("cancel only hides own layer and never closes title matches", async () => {
  await source();
  fake.sessions
    .get("source")!
    .push(pane(44, root, { title: "zs", tab_id: 55 }));
  await main([]);
  assert.equal(fake.mutations().length, 1);
  assert.ok(fake.mutations()[0].includes("hide-floating-panes"));
  assert.equal(fake.mutations()[0].at(-1), "10");
});

test("main directory selection leaves pane focus alone and cleans up", async () => {
  await source(await newSessionName(root));
  fake.sessions.get(process.env.ZELLIJ_SESSION_NAME!)!.push(pane(2, root));
  fake.picks = [["", root]];
  await main([]);
  assert.ok(fake.mutations().every((c) => c.includes("hide-floating-panes")));
  assert.equal(fake.mutations().length, 1);
});

async function workspaceWithAgents() {
  const path = await repo();
  fake.dirs = [path];
  await source("repo-with-spaces");
  fake.sessions.get("repo-with-spaces")!.push(
    pane(2, path, { title: "editor", is_focused: true }),
    pane(3, path, {
      title: "urgent agent",
      program_status: [{ app: "pi" }],
      attention: { status: "NeedsYou" },
    }),
    pane(4, path, {
      title: "other agent",
      program_status: [{ app: "pi" }],
      attention: { status: "Working" },
    }),
  );
  return path;
}

test("Enter on a worktree ignores pane visit history and preserves native focus", async () => {
  const path = await workspaceWithAgents();
  recordVisit({
    id: "editor",
    label: "editor",
    path,
    session: "repo-with-spaces",
    pane: 2,
  });
  fake.sessions.get("repo-with-spaces")![1].is_focused = false;
  fake.sessions.get("repo-with-spaces")![2].is_focused = true;
  const catalog = await new Catalog().discover();
  assert.ok(!catalog.targets.some((t) => t.pane === 2));
  fake.picks = [["", "⎇ main"]];
  await main([]);
  assert.equal(fake.calls.filter((c) => c[0] === "fzf").length, 1);
  assert.ok(fake.mutations().every((c) => c.includes("hide-floating-panes")));
});

test("without visit history worktree Enter does not force a pane either", async () => {
  await workspaceWithAgents();
  fake.picks = [["", "⎇ main"]];
  await main([]);
  assert.ok(fake.mutations().every((c) => c.includes("hide-floating-panes")));
  assert.equal(fake.calls.filter((c) => c[0] === "fzf").length, 1);
});

test("agents are directly selectable beneath their worktree without a drill-down", async () => {
  await workspaceWithAgents();
  mock.method(
    commands,
    "capture",
    (args: string[], options?: CommandOptions) => {
      if (args[0] === "fzf") {
        const input = options!.input!;
        assert.ok(input.indexOf("⎇ main") < input.indexOf("urgent agent"));
        assert.ok(input.indexOf("⎇ main") < input.indexOf("other agent"));
        assert.doesNotMatch(input, /editor/);
      }
      return fake.capture(args, options);
    },
  );
  fake.picks = [["", "Pane 4"]];
  await main([]);
  assert.equal(fake.calls.filter((c) => c[0] === "fzf").length, 1);
  assert.equal(fake.mutations().at(-1)!.at(-1), "terminal_4");
});

test("Tab switches the same picker to flat agents without recording a visit", async () => {
  const path = await workspaceWithAgents();
  let picks = 0;
  mock.method(
    commands,
    "capture",
    (args: string[], options?: CommandOptions) => {
      if (args[0] !== "fzf") return fake.capture(args, options);
      picks++;
      assert.match(
        args[args.indexOf("--bind") + 1],
        /^tab:transform:.*--toggle-view/,
      );
      assert.ok(args.includes("--expect=ctrl-r"));
      assert.ok(args.includes("--track") && args.includes("--id-nth=1"));
      const visible = options!
        .input!.split("\n")
        .map((line) => line.split("\t")[1])
        .join("\n");
      // Only the repo header is named after the repo; children carry it as their grey suffix.
      assert.equal(
        [...visible.matchAll(/^(\x1b\[[0-9;]*m)*repo with spaces/gm)].length,
        1,
      );
      const directory = dirname(
        args.find((arg) => arg.startsWith("--listen="))!.slice(9),
      );
      assert.equal(readlinkSync(join(directory, "rows")), "tree");
      assert.match(toggleView(directory), /^reload-sync:/);
      const flat = readFileSync(join(directory, "rows"), "utf8");
      assert.doesNotMatch(flat, /⎇ main|editor|└─/);
      assert.match(flat, /repo with spaces \/ main · Pane 4/);
      assert.equal(
        lastVisit({ id: "path", label: "path", kind: "worktree", path }),
        0,
      );
      const selected = flat.split("\n").find((line) => line.includes("Pane 4"));
      return { code: 0, stdout: `\n${selected}\n`, stderr: "" };
    },
  );
  await main([]);
  assert.equal(fake.mutations().at(-1)!.at(-1), "terminal_4");
  assert.equal(picks, 1);
});

test("flat agents are globally attention/recency sorted with checkout context once", async () => {
  const one = await repo("one"),
    two = await repo("two"),
    linked = join(root, "linked");
  await git(one, "worktree", "add", "-b", "task/fix", linked);
  const agent = (
    id: number,
    path: string | null,
    attention: Record<string, unknown>,
  ) => pane(id, path, { program_status: [{ app: "pi" }], attention });
  fake.sessions.set("one-session", [
    pane(1, one),
    agent(2, linked, { status: "Working" }),
    agent(3, linked, { status: "NeedsYou" }),
  ]);
  fake.sessions.set("two-session", [
    agent(4, two, { status: "Failed" }),
    agent(5, two, { status: "Done" }),
    agent(6, two, { status: "Idle" }),
    agent(7, two, { status: "NeedsYou", muted: "Pane" }),
    agent(8, null, { status: "Idle" }),
  ]);
  for (const [session, pane, age] of [
    ["one-session", 3, 3000],
    ["two-session", 4, 2000],
    ["two-session", 6, 1000],
  ] as const) {
    recordVisit({ id: "visit", label: "visit", kind: "agent", session, pane });
    const time = new Date(Date.now() - age);
    utimesSync(
      join(root, "cache/zs/visits", key("pane", session, pane)),
      time,
      time,
    );
  }
  const catalog = await new Catalog().discover(),
    agents = catalog.agentRows();
  assert.equal(agents.length, 7);
  assert.deepEqual(
    agents.slice(0, 4).map((row) => row.pane),
    [4, 3, 5, 6],
  );
  const linkedAgent = agents.find((row) => row.pane === 3)!;
  assert.match(renderRow(linkedAgent), /one \/ task\/fix · Pane 3/);
  assert.match(
    renderRow(agents.find((row) => row.pane === 4)!),
    /two \/ main · Pane 4/,
  );
  assert.match(
    renderRow(agents.find((row) => row.pane === 8)!),
    /two-session · Pane 8/,
  );
  const original = catalog.rows.find((row) => row.id === linkedAgent.id)!;
  assert.equal(original.display!.detail, "Pane 3");
  assert.deepEqual(linkedAgent.identity, original.identity);
  assert.deepEqual(fake.mutations(), []);
});

test("flat agents remain global when toggled from a repository drill-down", async () => {
  await workspaceWithAgents();
  const other = await repo("other");
  fake.sessions.set("other-session", [
    pane(7, other, { program_status: [{ app: "pi" }] }),
  ]);
  let picks = 0;
  mock.method(
    commands,
    "capture",
    (args: string[], options?: CommandOptions) => {
      if (args[0] === "fzf" && ++picks === 2) {
        assert.doesNotMatch(options!.input!, /Pane 7/);
        const directory = dirname(
          args.find((arg) => arg.startsWith("--listen="))!.slice(9),
        );
        toggleView(directory);
        const selected = readFileSync(join(directory, "rows"), "utf8")
          .split("\n")
          .find((line) => line.includes("other / main · Pane 7"));
        assert.ok(selected);
        return { code: 0, stdout: `\n${selected}\n`, stderr: "" };
      }
      return fake.capture(args, options);
    },
  );
  fake.picks = [["", "repo with spaces"]];
  await main([]);
  assert.deepEqual(fake.mutations().at(-1)!.slice(-4), [
    "--pane-id",
    "terminal_7",
    "--",
    "other-session",
  ]);
});

test("view toggling rejects unexpected pointers without replacing them", () => {
  const path = join(root, "rows");
  symlinkSync("unexpected", path);
  assert.throws(() => toggleView(root), /Invalid picker view/);
  assert.equal(readlinkSync(path), "unexpected");
});

for (const kind of ["main", "linked", "directory"]) {
  for (const empty of [false, true]) {
    test(`${kind} opens its exact-name live session with ${empty ? "no panes" : "a different cwd"}`, async () => {
      await source();
      let path = join(root, "directory");
      if (kind === "directory") mkdirSync(path);
      else {
        path = await repo("app");
        if (kind === "linked") {
          const linked = join(root, "linked");
          await git(path, "worktree", "add", "-b", "feature/fix", linked);
          path = linked;
        }
      }
      fake.dirs = [path];
      const name = await newSessionName(path);
      fake.sessions.set(name, empty ? [] : [pane(1, root)]);
      fake.sessions.set("unrelated", [
        pane(2, path, { program_status: [{ app: "pi" }] }),
      ]);
      const catalog = await new Catalog().discover();
      const row = catalog.rows.find(
        (r) =>
          r.path === path && (r.kind === "worktree" || r.kind === "directory"),
      )!;
      assert.deepEqual(row.sessions, [name]);
      assert.equal(row.open, true);
      assert.equal(
        row.session,
        undefined,
        "Enter must retain checkout validation",
      );
      assert.equal(
        catalog.rows.find((r) => r.kind === "repo")?.open,
        kind === "directory" ? undefined : true,
      );
      assert.ok(
        catalog.rows.some(
          (r) => r.kind === "session" && r.session === "unrelated",
        ),
      );
      assert.equal(
        catalog.agentRows().find((r) => r.session === "unrelated")!.path,
        path,
      );
      fake.picks = [
        [
          "",
          kind === "directory"
            ? `▱ ${path}`
            : kind === "linked"
              ? "⎇ feature/fix"
              : "⎇ main",
        ],
      ];
      await main([]);
      assert.deepEqual(fake.mutations().at(-1), [
        "zellij",
        "--session=source",
        "action",
        "switch-session",
        "--",
        name,
      ]);
      assert.ok(
        lastVisit({ id: "session-visit", kind: "session", session: name }) > 0,
      );
      assert.equal(fake.calls.filter((c) => c[0] === "fzf").length, 1);
    });
  }
}

test("matching cwd never reuses a custom or legacy session when the project session is absent", async () => {
  await source();
  const path = await repo("app");
  fake.dirs = [path];
  for (const name of ["custom", "app-deadbeef0123"]) {
    fake.sessions.set(name, [
      pane(2, path, { program_status: [{ app: "pi" }] }),
    ]);
    recordVisit({ id: name, session: name, path });
  }
  const catalog = await new Catalog().discover();
  const row = catalog.rows.find((r) => r.kind === "worktree")!;
  assert.deepEqual(row.sessions, []);
  assert.equal(row.open, false);
  assert.equal(catalog.rows.find((r) => r.kind === "repo")!.open, false);
  assert.equal(catalog.agentRows().length, 2);
  await assert.rejects(deleteSession(catalog, row), /No existing session/);
  fake.picks = [["", "⎇ main"]];
  await main([]);
  assert.deepEqual(fake.mutations().at(-1), [
    "zellij",
    "--session=source",
    "action",
    "switch-session",
    "--cwd",
    path,
    "--layout",
    "project",
    "--",
    "app",
  ]);
  assert.equal(fake.calls.filter((c) => c[0] === "fzf").length, 1);
});

test("custom sessions sharing a project cwd remain directly selectable", async () => {
  await source();
  const path = await repo("app");
  fake.sessions.set("custom", [pane(2, path)]);
  fake.picks = [["", "▤ custom"]];
  await main([]);
  assert.deepEqual(fake.mutations().at(-1), [
    "zellij",
    "--session=source",
    "action",
    "switch-session",
    "--",
    "custom",
  ]);
});

test("worktree Enter does not override native focus even on another checkout", async () => {
  const path = await workspaceWithAgents(),
    other = join(root, "other-checkout");
  await git(path, "worktree", "add", "-b", "other", other);
  fake.sessions
    .get("repo-with-spaces")!
    .push(pane(5, other, { is_focused: true }));
  recordVisit({
    id: "other",
    label: "other",
    path: other,
    session: "repo-with-spaces",
    pane: 5,
  });
  fake.picks = [["", "⎇ main"]];
  await main([]);
  assert.ok(fake.mutations().every((c) => c.includes("hide-floating-panes")));
});

test("session Enter uses a plain switch regardless of the last zs-visited pane", async () => {
  await source();
  fake.sessions.set("unmapped", [
    pane(2, null, { program_status: [{ app: "pi" }] }),
    pane(3, null, { program_status: [{ app: "pi" }], is_focused: true }),
  ]);
  fake.clients.set("unmapped", 0);
  recordVisit({ id: "recent", label: "recent", session: "unmapped", pane: 2 });
  fake.picks = [["", "▤ unmapped"]];
  await main([]);
  assert.deepEqual(fake.mutations().at(-1), [
    "zellij",
    "--session=source",
    "action",
    "switch-session",
    "--",
    "unmapped",
  ]);
  assert.equal(fake.calls.filter((c) => c[0] === "fzf").length, 1);
});

test("Esc from repository drill-down returns to the tree overview", async () => {
  await workspaceWithAgents();
  let picks = 0;
  mock.method(
    commands,
    "capture",
    (args: string[], options?: CommandOptions) => {
      if (args[0] === "fzf" && ++picks === 3) {
        assert.match(options!.input!, /⎇ main/);
        assert.match(options!.input!, /repo with spaces/);
        assert.doesNotMatch(options!.input!, /editor/);
        assert.match(options!.input!, /urgent agent/);
        assert.match(options!.input!, /other agent/);
      }
      return fake.capture(args, options);
    },
  );
  fake.picks = [["", "repo with spaces"], null, ["", "⎇ main"]];
  await main([]);
  assert.ok(fake.mutations().every((c) => c.includes("hide-floating-panes")));
  assert.equal(picks, 3);
});

test("an empty agent view can toggle back without navigating or recording visits", async () => {
  fake.dirs = [await repo()];
  await source();
  mock.method(
    commands,
    "capture",
    (args: string[], options?: CommandOptions) => {
      if (args[0] === "fzf") {
        const directory = dirname(
          args.find((arg) => arg.startsWith("--listen="))!.slice(9),
        );
        toggleView(directory);
        assert.equal(readFileSync(join(directory, "rows"), "utf8"), "");
        assert.match(toggleView(directory), /^reload-sync:/);
        assert.equal(
          readFileSync(join(directory, "rows"), "utf8"),
          options!.input,
        );
      }
      return fake.capture(args, options);
    },
  );
  await main([]);
  assert.ok(fake.mutations().every((c) => c.includes("hide-floating-panes")));
  assert.equal(existsSync(join(root, "cache", "zs", "visits")), false);
});

test("worktree Enter does not depend on an arbitrary pane identity", async () => {
  await workspaceWithAgents();
  mock.method(
    commands,
    "capture",
    (args: string[], options?: CommandOptions) => {
      if (args[0] === "fzf")
        fake.sessions.get("repo-with-spaces")![1].terminal_command =
          "replaced editor";
      return fake.capture(args, options);
    },
  );
  fake.picks = [["", "⎇ main"]];
  await main([]);
  assert.ok(fake.mutations().every((c) => c.includes("hide-floating-panes")));
});

test("dmenu worktree entry uses plain attach instead of reusing a window or focusing a pane", async () => {
  const path = await workspaceWithAgents();
  delete process.env.ZELLIJ_SESSION_NAME;
  delete process.env.ZELLIJ_PANE_ID;
  fake.launchHandler = (args) => {
    assert.deepEqual(args, [
      "kitty",
      "--directory",
      path,
      "zellij",
      "attach",
      "repo-with-spaces",
    ]);
    fake.clients.set("repo-with-spaces", 2);
    return {
      poll: () => undefined,
      wait: async () => ({ code: 0 }),
      release: () => {},
    };
  };
  fake.picks = [["", "├─ main"]];
  await main(["--dmenu"]);
  assert.equal(fake.calls.filter((c) => c[0] === "vicinae").length, 1);
  assert.deepEqual(fake.mutations(), []);
});

test("cancelling the overview never falls back to a session sharing the project cwd", async () => {
  const path = await workspaceWithAgents();
  fake.sessions.set("other", [pane(2, path)]);
  fake.clients.set("other", 0);
  fake.picks = [null];
  await main([]);
  assert.ok(fake.mutations().every((c) => c.includes("hide-floating-panes")));
  assert.equal(existsSync(join(root, "cache", "zs", "visits")), false);
});

test("list does not focus or mark seen", async () => {
  await source();
  const output = mock.method(console, "log", () => {});
  await main(["--list"]);
  assert.deepEqual(fake.mutations(), []);
  assert.doesNotMatch(String(output.mock.calls[0].arguments[0]), /\x1b/);
  assert.equal(existsSync(join(root, "cache", "zs", "visits")), false);
});

test("preview uses snapshot only", async () => {
  const file = join(root, "preview.json");
  writeFileSync(file, JSON.stringify({ opaque: "path: /repo" }));
  const output = mock.method(console, "log", () => {});
  await main(["--preview", file, "opaque"]);
  assert.deepEqual(output.mock.calls[0].arguments, ["path: /repo"]);
  assert.deepEqual(fake.calls, []);
  assert.equal(existsSync(join(root, "cache", "zs", "visits")), false);
});

test("dmenu duplicate labels remain distinct", async () => {
  fake.picks = [["", "2. same"]];
  const [, row] = await choose(
    [
      { id: "one", label: "same" },
      { id: "two", label: "same" },
    ],
    true,
  );
  assert.equal(row!.id, "two");
});

async function removableWorktree() {
  const base = await repo(),
    tree = join(root, "worktree with 'quote'");
  writeFileSync(join(base, "tracked"), "original\n");
  writeFileSync(join(base, ".gitignore"), "ignored\n");
  await git(base, "add", "tracked", ".gitignore");
  await git(
    base,
    "-c",
    "user.name=Fixture",
    "-c",
    "user.email=fixture@example.invalid",
    "commit",
    "-m",
    "fixture files",
  );
  await git(base, "worktree", "add", "-b", "feature", tree);
  fake.dirs = [base, tree];
  const catalog = await new Catalog().discover();
  const row = catalog.rows.find(
    (r) => r.kind === "worktree" && r.path === tree,
  )!;
  return { base, tree, catalog, row };
}
const removals = () =>
  fake.calls.filter(
    (c) => c[0] === "git" && c.includes("worktree") && c.includes("remove"),
  );

test("confirmed worktree removal keeps the branch, main checkout and all sessions", async () => {
  const { base, tree, catalog, row } = await removableWorktree();
  mock.method(
    commands,
    "capture",
    (args: string[], options?: CommandOptions) => {
      if (args[0] === "fzf")
        assert.ok(options?.input?.includes(JSON.stringify(tree)));
      return fake.capture(args, options);
    },
  );
  fake.picks = [["", "REMOVE "]];
  await removeWorktree(catalog, row);
  assert.equal(existsSync(tree), false);
  assert.ok(existsSync(base));
  await git(base, "show-ref", "--verify", "refs/heads/feature");
  assert.deepEqual(removals(), [
    ["git", "--git-dir", row.repo!, "worktree", "remove", "--", tree],
  ]);
  assert.deepEqual(fake.mutations(), []);
  assert.ok(!fake.calls.some((c) => c[0] === "gh"));
});

test("worktree removal requires Enter on REMOVE, never Cancel or another action key", async () => {
  const { tree, catalog, row } = await removableWorktree();
  for (const pick of [
    null,
    ["", "Cancel"],
    ["tab", "REMOVE "],
    ["ctrl-x", "REMOVE "],
    ["ctrl-d", "REMOVE "],
    ["ctrl-r", "REMOVE "],
  ] as ([string, string] | null)[]) {
    fake.picks = [pick];
    await removeWorktree(catalog, row);
    assert.ok(existsSync(tree));
    assert.deepEqual(removals(), []);
  }
});

test("main checkout, locked worktrees and non-worktree rows cannot be removed", async () => {
  const { base, tree, catalog, row } = await removableWorktree();
  await assert.rejects(
    removeWorktree(
      catalog,
      catalog.rows.find((r) => r.kind === "repo")!,
    ),
    /Select a Git worktree row/,
  );
  await assert.rejects(
    removeWorktree(
      catalog,
      catalog.rows.find((r) => r.kind === "worktree" && r.path === base)!,
    ),
    /main checkout/,
  );
  await git(base, "worktree", "lock", "--reason", "keep me", tree);
  await assert.rejects(removeWorktree(catalog, row), /locked/);
  assert.deepEqual(removals(), []);
});

for (const state of ["tracked", "staged", "untracked"]) {
  test(`${state} files prevent worktree removal without force`, async () => {
    const { tree, catalog, row } = await removableWorktree();
    writeFileSync(
      join(tree, state === "staged" ? "tracked" : state),
      "do not discard\n",
    );
    if (state === "staged") await git(tree, "add", "tracked");
    await assert.rejects(
      removeWorktree(catalog, row),
      /changed or untracked file; nothing removed/,
    );
    assert.equal(
      readFileSync(join(tree, state === "staged" ? "tracked" : state), "utf8"),
      "do not discard\n",
    );
    assert.deepEqual(removals(), []);
  });
}

test("ignored files are named in the confirmation and removed with the checkout", async () => {
  const { tree, catalog, row } = await removableWorktree();
  writeFileSync(join(tree, "ignored"), "build output\n");
  // The fake picker only finds the row if the confirmation names what gets deleted.
  fake.picks = [["", "also deletes ignored: ignored"]];
  await removeWorktree(catalog, row);
  assert.ok(!existsSync(tree));
});

test("caller cwd and immutable task root protect a worktree even outside Zellij", async () => {
  const { tree, catalog, row } = await removableWorktree();
  process.chdir(tree);
  await assert.rejects(
    removeWorktree(catalog, row),
    /current checkout or task root/,
  );
  process.chdir(root);
  process.env.PI_TASK_ROOT = tree;
  await assert.rejects(
    removeWorktree(catalog, row),
    /current checkout or task root/,
  );
  assert.deepEqual(removals(), []);
});

test("all live panes, launch bindings and valid agent markers protect occupied worktrees", async () => {
  const { tree, catalog, row } = await removableWorktree();
  for (const p of [
    pane(1, join(tree, "subdir"), { is_selectable: false }),
    pane(1, root, {
      terminal_command: `env PI_TASK_ROOT=${tree} PI_TASK_REVIEW_STATE=/state pi`,
    }),
  ]) {
    fake.sessions.set("occupied", [p]);
    await assert.rejects(
      removeWorktree(catalog, row),
      /occupied by a live Zellij pane/,
    );
  }
  fake.sessions.clear();
  marker({ taskRoot: tree });
  await assert.rejects(
    removeWorktree(catalog, row),
    /occupied by a live agent/,
  );
  assert.deepEqual(removals(), []);
});

test("uninspectable sessions and unknown live cwd fail closed for worktree removal", async () => {
  const { catalog, row } = await removableWorktree();
  fake.sessions.set("unavailable", null);
  await assert.rejects(
    removeWorktree(catalog, row),
    /Cannot verify session occupancy/,
  );
  // A confirmed saved session has no live panes and must not block removal checks.
  fake.resurrectable.add("unavailable");
  fake.sessions.set("unknown", [pane(1, null)]);
  await assert.rejects(
    removeWorktree(catalog, row),
    /Cannot verify a live pane's cwd/,
  );
  fake.resurrectable.clear();
  fake.sessions.clear();
  fake.sessions.set("unknown", [pane(1, null)]);
  await assert.rejects(
    removeWorktree(catalog, row),
    /Cannot verify a live pane's cwd/,
  );
  assert.deepEqual(removals(), []);
});

for (const change of ["dirty", "HEAD", "occupied", "locked", "directory"]) {
  test(`worktree removal rechecks ${change} changes made during confirmation`, async () => {
    const { base, tree, catalog, row } = await removableWorktree();
    mock.method(
      commands,
      "capture",
      async (args: string[], options?: CommandOptions) => {
        if (args[0] === "fzf") {
          if (change === "dirty")
            writeFileSync(join(tree, "ignored"), "new data\n");
          if (change === "HEAD")
            await git(
              tree,
              "-c",
              "user.name=Fixture",
              "-c",
              "user.email=fixture@example.invalid",
              "commit",
              "--allow-empty",
              "-m",
              "changed",
            );
          if (change === "occupied")
            fake.sessions.set("new-session", [pane(1, tree)]);
          if (change === "locked") await git(base, "worktree", "lock", tree);
          if (change === "directory") {
            renameSync(tree, tree + ".moved");
            cpSync(tree + ".moved", tree, { recursive: true });
          }
        }
        return fake.capture(args, options);
      },
    );
    fake.picks = [["", "REMOVE "]];
    await assert.rejects(
      removeWorktree(catalog, row),
      /changed or untracked|HEAD changed|occupied|locked|directory changed/,
    );
    assert.ok(existsSync(tree));
    assert.deepEqual(removals(), []);
  });
}

test("Ctrl-X removes a worktree then refreshes without deleting its Zellij session", async () => {
  const { base, tree } = await removableWorktree();
  await source();
  fake.picks = [["ctrl-x", "⎇ feature"], ["", "REMOVE "], null];
  await main([]);
  assert.equal(existsSync(tree), false);
  await git(base, "show-ref", "--verify", "refs/heads/feature");
  assert.ok(
    fake.calls.find((c) => c[0] === "fzf")!.includes("--expect=ctrl-r"),
  );
  assert.ok(fake.sessions.has("source"));
  assert.ok(fake.mutations().every((c) => c.includes("hide-floating-panes")));
  assert.equal(removals().length, 1);
  assert.equal(fake.calls.filter((c) => c[0] === "zoxide").length, 3);
});

test("Ctrl-D refuses to kill the picker's own session", async () => {
  await source();
  const row: Row = { id: "s", label: "s", kind: "session", session: "source" };
  await assert.rejects(
    deleteSession(await new Catalog().discover(), row),
    /session this picker runs in/,
  );
  assert.deepEqual(fake.mutations(), []);
});

test("Ctrl-D kills live sessions then deletes saved state without confirmation", async () => {
  const row = target();
  await deleteSession(await new Catalog().discover(), row);
  assert.deepEqual(fake.mutations(), [
    ["zellij", "kill-session", "--", row.session],
  ]);
  assert.ok(fake.resurrectable.has(row.session!));
  const catalog = await new Catalog().discover();
  const saved = catalog.rows.find((r) => r.session === row.session)!;
  assert.match(renderRow(saved, false), /♻ resurrectable/);
  await deleteSession(catalog, saved);
  assert.deepEqual(fake.mutations().at(-1), [
    "zellij",
    "delete-session",
    "--",
    row.session,
  ]);
  assert.ok(!fake.sessions.has(row.session!));
  assert.ok(!fake.resurrectable.has(row.session!));
  assert.ok(!fake.calls.some((c) => c[0] === "fzf"));
});

test("worktree Ctrl-D twice refreshes into a fresh session without confirmation", async () => {
  await source();
  const path = await repo("app");
  fake.dirs = [path];
  fake.sessions.set("app", [pane(1, path)]);
  fake.picks = [
    ["ctrl-d", "⎇ main"],
    ["ctrl-d", "⎇ main"],
    ["", "⎇ main"],
  ];
  await main([]);
  assert.deepEqual(fake.mutations().slice(0, 2), [
    ["zellij", "kill-session", "--", "app"],
    ["zellij", "delete-session", "--", "app"],
  ]);
  assert.deepEqual(fake.mutations().at(-1), [
    "zellij",
    "--session=source",
    "action",
    "switch-session",
    "--cwd",
    path,
    "--layout",
    "project",
    "--",
    "app",
  ]);
  // Both deletions ran inside the same open picker, which reloaded in place.
  assert.equal(fake.calls.filter((c) => c[0] === "fzf").length, 1);
  assert.equal(fake.headers.length, 2);
  for (const label of fake.headers) assert.doesNotMatch(label, /Cannot|No existing|failed/);
  assert.ok(existsSync(path));
});

test("a refused action shows its reason in the input label and keeps the picker open", async () => {
  await source();
  const path = await repo("app");
  fake.dirs = [path];
  fake.picks = [["ctrl-x", "⎇ main"], ["ctrl-d", "⎇ main"], null];
  await main([]);
  assert.deepEqual(fake.headers, [
    " Repo / worktree  Cannot remove the main checkout ",
    " Repo / worktree  No existing session belongs to this row ",
  ]);
  assert.equal(fake.calls.filter((c) => c[0] === "fzf").length, 1);
  assert.ok(
    !fake
      .mutations()
      .some((c) => ["kill-session", "delete-session"].includes(c[1])),
  );
});

test("repo deletion offers only exact-name project sessions, not agents sharing their cwd", async () => {
  const path = await repo("app"),
    linked = join(root, "linked");
  await git(path, "worktree", "add", "-b", "feature", linked);
  fake.dirs = [path];
  fake.sessions.set("app", [pane(1, root)]);
  fake.sessions.set("app--feature", [pane(2, root)]);
  fake.sessions.set("unrelated", [
    pane(3, linked, { program_status: [{ app: "pi" }] }),
  ]);
  const catalog = await new Catalog().discover(),
    row = catalog.rows.find((r) => r.kind === "repo")!;
  fake.picks = [null];
  await deleteSession(catalog, row);
  assert.deepEqual(fake.mutations(), []);
  fake.picks = [["", "app--feature — kill"]];
  await deleteSession(catalog, row);
  assert.deepEqual(fake.mutations(), [
    ["zellij", "kill-session", "--", "app--feature"],
  ]);
  const primary = catalog.rows.find(
    (r) => r.kind === "worktree" && r.path === path,
  )!;
  await deleteSession(catalog, primary);
  assert.deepEqual(fake.mutations().at(-1), [
    "zellij",
    "kill-session",
    "--",
    "app",
  ]);
  assert.ok(fake.sessions.get("unrelated"));
});

test("kill refuses sessions with multiple clients", async () => {
  const row = target(),
    catalog = await new Catalog().discover();
  fake.clients.set(row.session!, 2);
  await assert.rejects(deleteSession(catalog, row), /multiple clients/);
  assert.deepEqual(fake.mutations(), []);
});

for (const change of ["live", "unavailable", "missing", "racing"] as const) {
  test(`saved-session deletion refuses a session that becomes ${change}`, async () => {
    fake.sessions.set("saved", null);
    fake.resurrectable.add("saved");
    const catalog = await new Catalog().discover(),
      row = catalog.rows.find((r) => r.session === "saved")!;
    if (change === "live") fake.sessions.set("saved", []);
    if (change === "unavailable") fake.resurrectable.delete("saved");
    if (change === "missing") fake.sessions.delete("saved");
    if (change === "racing")
      mock.method(
        commands,
        "capture",
        (args: string[], options?: CommandOptions) => {
          if (args[1] === "delete-session") fake.sessions.set("saved", []);
          return fake.capture(args, options);
        },
      );
    await assert.rejects(
      deleteSession(catalog, row),
      /changed since|not confirmed|disappeared|running/,
    );
    if (change === "racing")
      assert.deepEqual(fake.mutations(), [
        ["zellij", "delete-session", "--", "saved"],
      ]);
    else assert.deepEqual(fake.mutations(), []);
  });
}

test("unavailable-session deletion requires verified saved state", async () => {
  fake.sessions.set("saved", null);
  const catalog = await new Catalog().discover(),
    row = catalog.rows.find((r) => r.session === "saved")!;
  await assert.rejects(
    deleteSession(catalog, row),
    /not confirmed as resurrectable/,
  );
  assert.deepEqual(fake.mutations(), []);
});

test("delete refuses changed session", async () => {
  const row = target(),
    catalog = await new Catalog().discover();
  fake.sessions.get(row.session!)!.push(pane(3));
  await assert.rejects(deleteSession(catalog, row), /changed since/);
  assert.deepEqual(fake.mutations(), []);
});

test("external attach refuses a leading-dash session name rather than passing it as an option", async () => {
  fake.sessions.set("-saved", null);
  fake.resurrectable.add("-saved");
  await assert.rejects(
    navigation(
      { id: "saved", label: "saved", kind: "session", session: "-saved" },
      null,
    ),
    /name starts with '-'/,
  );
  assert.deepEqual(fake.mutations(), []);
});

test("attach sanitizes stale task environment and waits for the terminal", async () => {
  const row = target();
  Object.assign(process.env, {
    PI_TASK_ROOT: "/stale",
    PI_TASK_REVIEW_STATE: "/wrong",
    PI_TASK_SHARED: "1",
  });
  let waited = false,
    released = false;
  fake.launchHandler = (args, options) => {
    assert.ok(
      !("PI_TASK_ROOT" in options.env) &&
        !("PI_TASK_REVIEW_STATE" in options.env),
    );
    assert.deepEqual(args, ["zellij", "attach", row.session]);
    fake.clients.set(row.session!, 1);
    return {
      poll: () => undefined,
      wait: async () => {
        waited = true;
        return { code: 0 };
      },
      release: () => {
        released = true;
      },
    };
  };
  await navigation(row, null);
  assert.ok(waited && released);
});

test("attention colors respect native seen/muted state and fallback uncertainty", () => {
  const cases: [
    Record<string, unknown>,
    { status: string } | undefined,
    string,
  ][] = [
    [{ status: "NeedsYou" }, undefined, "1;31"],
    [{ status: "Failed" }, undefined, "1;31"],
    [{ status: "Done" }, undefined, "1;32"],
    [{ status: "Working" }, undefined, "33"],
    [{ status: "Quiet" }, undefined, "36"],
    [{ status: "NewOutput" }, undefined, "36"],
    [{ status: "Idle" }, undefined, "2"],
    [{ status: "Done", seen: true }, undefined, "2"],
    [{ status: "Failed", seen: true }, undefined, "2"],
    [{ status: "NeedsYou", muted: "Pane" }, undefined, "2"],
    [{ status: "Idle" }, { status: "waiting" }, "1;31"],
    [{ status: "Idle", muted: "Pane" }, { status: "waiting" }, "2"],
  ];
  for (const [native, marker, style] of cases) {
    const activity = attention({ attention: native }, marker);
    const row: Row = {
      id: "agent",
      label: "plain",
      kind: "agent",
      rank: activity.rank,
      activity,
      display: { prefix: "  └─ ", name: "Pi", detail: "/repo" },
    };
    const compact = attentionText(activity, true);
    if (compact === "○ idle") assert.doesNotMatch(renderRow(row), /idle/);
    else
      assert.ok(
        renderRow(row).includes(`\x1b[${style}m${compact}\x1b[0m`),
        attentionText(activity),
      );
    assert.doesNotMatch(renderRow(row), /Zellij/);
    if (marker) assert.match(renderRow(row), /Pi waiting · seen unknown/);
  }
});
test("compact rows retain attention and end in a grey repo name without paths or repo icons", async () => {
  const path = await repo("repo · with delimiters");
  fake.dirs = [path];
  fake.sessions.set(await newSessionName(path), [
    pane(1, path, {
      attention: { status: "NeedsYou" },
      program_status: [{ app: "pi" }],
    }),
  ]);
  const rows = (await new Catalog().discover()).rows;
  for (const kind of ["repo", "worktree", "agent"]) {
    const row = rows.find((r) => r.kind === kind)!;
    assert.equal(row.rank, 6);
    if (kind !== "repo")
      assert.match(renderRow(row), /\x1b\[1;31m! needs you\x1b\[0m/);
    assert.ok(!renderRow(row).includes(path));
    if (kind !== "repo")
      assert.match(
        renderRow(row),
        /\x1b\[90m  repo · with delimiters\x1b\[0m$/,
      );
    assert.ok(rowPreview(row).includes(path));
    assert.match(rowPreview(row), /Zellij/);
    assert.doesNotMatch(rowLabel(row), /\x1b/);
  }
  assert.equal(
    renderRow(rows.find((r) => r.kind === "repo")!).replace(
      /\x1b\[[0-9;]*m/g,
      "",
    ),
    "repo · with delimiters",
  );
  assert.match(
    rowPreview(rows.find((r) => r.kind === "worktree")!),
    /sessions: repo-with-delimiters/,
  );
  assert.match(renderRow(rows.find((r) => r.kind === "worktree")!), /⎇ main/);
  assert.match(renderRow(rows.find((r) => r.kind === "agent")!), /◆ shell/);
  fake.sessions.clear();
  const closed = (await new Catalog().discover()).rows.find(
    (r) => r.kind === "worktree",
  )!;
  assert.match(renderRow(closed), /\x1b\[90m⎇ main/);
  assert.doesNotMatch(renderRow(closed), /closed|idle/);
});

test("agent rows show Pane numbers with session identity only in the preview", async () => {
  for (const session of ["session-a", "session-b", "unmapped-agent"]) {
    fake.sessions.set(session, [
      pane(7, session === "unmapped-agent" ? null : root, {
        program_status: [{ app: "pi" }],
      }),
    ]);
  }
  const agents = (await new Catalog().discover()).rows.filter(
    (row) => row.kind === "agent",
  );
  assert.equal(agents.length, 3);
  assert.equal(new Set(agents.map((row) => row.id)).size, 3);
  for (const row of agents) {
    assert.match(renderRow(row), /Pane 7/);
    assert.ok(!renderRow(row).includes(row.session!));
    assert.ok(rowPreview(row).includes(`session: ${row.session}`));
    await selectedPane(row);
  }
});

test("idle, acknowledged and muted live checkouts stay white while closed checkouts are gray", async () => {
  const path = await repo("app"),
    closed = join(root, "parked");
  await git(path, "worktree", "add", "-b", "parked", closed);
  fake.dirs = [path];
  for (const native of [
    { status: "Idle" },
    { status: "Done", seen: true },
    { status: "NeedsYou", muted: "Pane" },
  ]) {
    fake.sessions.set("app", [pane(1, path, { attention: native })]);
    const catalog = await new Catalog().discover();
    const open = catalog.rows.find(
      (r) => r.kind === "worktree" && r.path === path,
    )!;
    const shut = catalog.rows.find(
      (r) => r.kind === "worktree" && r.path === closed,
    )!;
    assert.equal(open.rank, 0);
    assert.equal(open.open, true);
    assert.equal(shut.open, false);
    assert.match(renderRow(open), /\x1b\[37m⎇ main/);
    assert.match(renderRow(shut), /\x1b\[90m⎇ parked/);
    assert.match(
      renderRow(catalog.rows.find((r) => r.kind === "repo")!),
      /\x1b\[1;37mapp/,
    );
    assert.doesNotMatch(renderRow(open), /\[open\]|\[closed\]/);
    assert.match(renderRow(open, false), /\[open\]/);
    assert.match(renderRow(shut, false), /\[closed\]/);
  }
  fake.sessions.clear();
  const catalog = await new Catalog().discover();
  assert.match(
    renderRow(catalog.rows.find((r) => r.kind === "repo")!),
    /\x1b\[1;90mapp/,
  );
});

test("uninspectable sessions remain explicitly unavailable rather than claiming closed", async () => {
  fake.sessions.set("unavailable", null);
  fake.sessions.set("live-empty", []);
  const catalog = await new Catalog().discover();
  const unavailable = catalog.rows.find((r) => r.session === "unavailable")!;
  const live = catalog.rows.find((r) => r.session === "live-empty")!;
  assert.equal(unavailable.open, undefined);
  assert.match(renderRow(unavailable), /unavailable/);
  assert.doesNotMatch(renderRow(unavailable), /resurrectable/);
  assert.doesNotMatch(renderRow(unavailable, false), /\[closed\]/);
  assert.match(renderRow(live), /\x1b\[37m▤ live-empty/);
});

test("saved sessions are visibly resurrectable rather than unavailable", async () => {
  fake.sessions.set("saved", null);
  fake.resurrectable.add("saved");
  const row = (await new Catalog().discover()).rows.find(
    (r) => r.session === "saved",
  )!;
  assert.equal(row.open, false);
  assert.match(renderRow(row), /resurrectable/);
  assert.doesNotMatch(renderRow(row), /unavailable/);
  assert.match(rowPreview(row), /status: ♻ resurrectable/);
  assert.match(rowLabel(row), /♻ resurrectable/);
  assert.match(renderRow(row, false), /♻ resurrectable/);
});

test("saved main and linked worktrees show recycle badges without duplicate session rows", async () => {
  const path = await repo("app"),
    linked = join(root, "linked");
  await git(path, "checkout", "-b", "integration");
  await git(path, "worktree", "add", "-b", "task/saved", linked);
  fake.dirs = [path];
  for (const name of ["app", "app--task-saved"]) {
    fake.sessions.set(name, null);
    fake.resurrectable.add(name);
  }
  fake.sessions.set("didactic-zebra", null);
  fake.resurrectable.add("didactic-zebra");
  const catalog = await new Catalog().discover();
  assert.deepEqual(
    catalog.rows.filter((r) => r.kind === "session").map((r) => r.session),
    ["didactic-zebra"],
  );
  const primary = catalog.rows.find(
    (r) => r.kind === "worktree" && r.path === path,
  )!;
  assert.equal(primary.branch, "integration");
  assert.equal(primary.savedSession, "app");
  for (const row of catalog.rows.filter((r) => r.kind === "worktree")) {
    assert.equal(row.savedSession, await newSessionName(row.path!));
    assert.equal(
      row.session,
      undefined,
      "Enter must retain checkout validation",
    );
    assert.match(rowLabel(row), /♻ resurrectable/);
    assert.match(renderRow(row), /♻ resurrectable/);
    assert.match(renderRow(row, false), /♻ resurrectable/);
    assert.ok(rowPreview(row).includes(`sessions: ${row.savedSession}`));
  }
  fake.picks = [["", "app--task-saved — ♻ delete saved session"]];
  await deleteSession(
    catalog,
    catalog.rows.find((r) => r.kind === "repo")!,
  );
  assert.deepEqual(fake.mutations(), [
    ["zellij", "delete-session", "--", "app--task-saved"],
  ]);
  assert.ok(fake.resurrectable.has("app"));
  assert.ok(existsSync(linked));
});

test("ambiguous saved names stay selectable only as sessions, not inferred worktrees", async () => {
  const path = await repo("app"),
    first = join(root, "first"),
    second = join(root, "second");
  await git(path, "worktree", "add", "-b", "task/fix", first);
  await git(path, "worktree", "add", "-b", "task-fix", second);
  fake.dirs = [path];
  fake.sessions.set("app--task-fix", null);
  fake.resurrectable.add("app--task-fix");
  const catalog = await new Catalog().discover();
  for (const row of catalog.rows.filter(
    (r) => r.kind === "worktree" && r.path !== path,
  )) {
    assert.equal(row.savedSession, undefined);
    assert.doesNotMatch(renderRow(row), /♻/);
    await assert.rejects(deleteSession(catalog, row), /No existing session/);
  }
  assert.match(
    renderRow(catalog.rows.find((r) => r.kind === "session")!),
    /♻ resurrectable/,
  );
  assert.deepEqual(fake.mutations(), []);
});

test("rendered metadata cannot inject terminal controls or row delimiters", () => {
  const hostile = "bad\x1b]0;title\x07\n\t\u202e";
  const row: Row = {
    id: "safe",
    label: hostile,
    kind: "repo",
    status: hostile,
    display: { prefix: hostile, name: hostile, detail: hostile },
  };
  const rendered = renderRow(row).replace(/\x1b\[[0-9;]*m/g, "");
  assert.doesNotMatch(rendered, /[\x00-\x1f\u202e]/);
  assert.doesNotMatch(
    renderRow({ id: "confirmation", label: hostile }),
    /[\x00-\x1f\u202e]/,
  );
  assert.equal(row.id, "safe");
});

test("NO_COLOR keeps icons and state words without fzf or row colors", async () => {
  process.env.NO_COLOR = "1";
  const row: Row = {
    id: "opaque",
    label: "plain",
    kind: "agent",
    activity: attention({ attention: { status: "NeedsYou" } }),
    rank: 6,
    display: { prefix: "", name: "Pi", detail: "/repo" },
  };
  let input = "";
  mock.method(
    commands,
    "capture",
    async (args: string[], options?: CommandOptions) => {
      input = options?.input ?? "";
      return fake.capture(args, options);
    },
  );
  fake.picks = [["", "opaque"]];
  assert.equal((await choose([row]))[1], row);
  assert.match(input, /◆ Pi  ! needs you/);
  assert.doesNotMatch(input, /\x1b/);
  assert.ok(fake.calls.at(-1)!.includes("--color=bw"));
});

test("dmenu uses unchanged plain labels rather than the fzf display", async () => {
  const row = new Catalog().addRow("repo", {
    label: "plain repository · Zellij",
    path: root,
    rank: 6,
    display: { prefix: "", name: "decorated repository", detail: root },
  });
  mock.method(
    commands,
    "capture",
    async (args: string[], options?: CommandOptions) => {
      assert.equal(options?.input, "1. plain repository · Zellij\n");
      return fake.capture(args, options);
    },
  );
  fake.picks = [["", "1. plain"]];
  assert.equal((await choose([row], true))[1], row);
});

test("real fzf searches compact names, activity and PRs without coloring selection IDs", async () => {
  const row = new Catalog().addRow("worktree", {
    label: "plain label",
    path: root,
    activity: attention({ attention: { status: "Working" } }),
    rank: 1,
    pullRequests: [
      {
        repository: "owner/repo",
        number: 123,
        title: "fixture",
        state: "OPEN",
        isDraft: false,
      },
    ],
    display: {
      prefix: "  ├─ ",
      name: "feature · with spaces",
      detail: "/repo/context-only",
    },
  });
  let input = "";
  mock.method(
    commands,
    "capture",
    async (args: string[], options?: CommandOptions) => {
      input = options?.input ?? "";
      return fake.capture(args, options);
    },
  );
  fake.picks = [["", row.id]];
  assert.equal((await choose([row]))[1], row);
  assert.ok(input.startsWith(`${row.id}\t\x1b[`));
  const args = fake.calls.find((c) => c[0] === "fzf")!;
  assert.ok(args.includes("--ansi"));
  assert.doesNotMatch(input, /context-only/);
  assert.ok(rowPreview(row).includes(root));
  assert.doesNotMatch(input.split("\t")[2], /\x1b|\[\d+(?:;\d+)*m/);
  for (const query of ["", "feature", "working", "#123"]) {
    const result = await filterInput(input, query);
    assert.equal(result.code, 0, result.stderr);
    assert.equal(result.stdout.trim().split("\t")[0], row.id);
    assert.equal(
      result.stdout,
      input,
      "Filtering must preserve the original ANSI-colored row byte-for-byte",
    );
  }
});

test("real fzf matches visible labels but not opaque selection IDs", async () => {
  const input =
    "opaque\tAlpha worktree\tAlpha worktree\nsecond\tBeta agent\tBeta agent\n";
  const result = await filterInput(input, "Alpha");
  assert.equal(result.code, 0, result.stderr);
  assert.equal(result.stdout, "opaque\tAlpha worktree\tAlpha worktree\n");
  const absent = await filterInput(input, "opaque");
  assert.equal(absent.code, 0, absent.stderr);
  assert.equal(absent.stdout, "");
});

test("short queries rank close names ahead of weaker fuzzy matches without changing the empty view", async () => {
  const input =
    "other\tdash0\tdash0 working · /home/lucas/git/dash0\n" +
    "shiny\tshinyflakes\tshinyflakes closed · /home/lucas/shinyflakes\n" +
    "second\tshinyflakes task\tshinyflakes task · /home/lucas/shinyflakes\n";
  assert.equal((await filterInput(input, "")).stdout, input);
  const result = await filterInput(input, "sh");
  assert.equal(result.code, 0, result.stderr);
  assert.deepEqual(
    result.stdout
      .trim()
      .split("\n")
      .map((line) => line.split("\t")[0]),
    ["shiny", "second", "other"],
  );
});

test("matching repository names outrank shorter path matches without changing empty order", async () => {
  const rows: Row[] = [
    {
      id: "path",
      label: "shell",
      kind: "directory",
      display: { prefix: "▸ ", name: "shell", detail: root },
    },
    {
      id: "repo",
      label: "shinyflakes",
      kind: "repo",
      display: { prefix: "", name: "shinyflakes", detail: root },
    },
    {
      id: "branch",
      label: "main · shinyflakes",
      kind: "worktree",
      search: "shinyflakes main",
      display: { prefix: "  ├─ ", name: "main", detail: root },
    },
  ];
  let input = "";
  mock.method(
    commands,
    "capture",
    async (args: string[], options?: CommandOptions) => {
      input = options?.input ?? "";
      return fake.capture(args, options);
    },
  );
  await choose(rows);
  assert.equal(input.split("\n")[1].split("\t")[3], "shinyflakes");
  assert.equal((await filterInput(input, "")).stdout, input);
  const result = await filterInput(input, "sh");
  assert.equal(result.code, 0, result.stderr);
  assert.deepEqual(
    result.stdout
      .trim()
      .split("\n")
      .map((line) => line.split("\t")[0]),
    ["repo", "path", "branch"],
  );
});

test("panes of a scratch session stay under that session even inside a repo", async () => {
  const path = await repo("app");
  fake.dirs = [path];
  fake.sessions.set(await newSessionName(path), [pane(1, path)]);
  fake.sessions.set("scratchpad", [
    pane(2, path, { program_status: [{ app: "claude" }] }),
  ]);
  const rows = (await new Catalog().discover()).rows;
  const scratch = rows.findIndex((r) => r.kind === "session" && r.session === "scratchpad");
  assert.ok(scratch >= 0);
  assert.equal(rows[scratch + 1].pane, 2);
  assert.ok(!rows.some((r) => r.pane === 2 && r.repo));
});

test("repo searches include children and branch searches include agents in both views", async () => {
  const path = await workspaceWithAgents();
  const linked = join(root, "linked");
  await git(path, "worktree", "add", "-b", "feature/search", linked);
  fake.sessions.set(await newSessionName(linked), [
    pane(7, linked, { program_status: [{ app: "pi" }] }),
  ]);
  const unrelated = await repo("unrelated");
  fake.sessions.set(await newSessionName(unrelated), [
    pane(8, unrelated, { program_status: [{ app: "pi" }] }),
  ]);
  const catalog = await new Catalog().discover();
  const rows = catalog.rows.filter((r) => r.kind !== "workspace");
  const agents = catalog.agentRows();
  mock.method(commands, "capture", async (args: string[]) => {
    assert.equal(args[0], "fzf");
    assert.ok(args.includes("--disabled") && args.includes("--with-nth={2}"));
    assert.ok(args.includes("--with-shell=bash --noprofile --norc -c"));
    const start = args
      .find((arg) => arg.startsWith("start:"))!
      .replace(/^start:unbind\([^)]*\)\+/, "start:");
    assert.ok(start.includes("query=$FZF_QUERY"));
    const change = args.find((arg) => arg.startsWith("change:transform:"))!;
    assert.ok(
      change.includes(
        start.slice("start:reload-sync:".length).replaceAll("'", "'\\''"),
      ),
    );
    const directory = dirname(
      args.find((arg) => arg.startsWith("--listen="))!.slice(9),
    );
    for (const view of [rows, agents]) {
      const input = readFileSync(join(directory, "rows"), "utf8");
      const expected = view.filter(
        (r) => r.repo === catalog.locations.get(path)!.repo,
      );
      assert.ok(expected.length < view.length);
      const result = await filterInput(input, "'repo with spaces");
      assert.equal(result.code, 0, result.stderr);
      assert.deepEqual(
        result.stdout
          .trim()
          .split("\n")
          .map((line) => line.split("\t")[0]),
        expected.map((r) => r.id),
      );
      const branch = await filterInput(
        input,
        "'repo with spaces feature/search",
      );
      assert.equal(branch.code, 0, branch.stderr);
      assert.deepEqual(
        branch.stdout
          .trim()
          .split("\n")
          .map((line) => line.split("\t")[0]),
        view.filter((r) => r.path === linked).map((r) => r.id),
      );
      const none = await filterInput(
        input,
        "'repo with spaces !main !feature/search",
      );
      assert.equal(none.code, 0, none.stderr);
      assert.equal(
        none.stdout.trim().split("\n").filter(Boolean).length,
        view === rows ? 1 : 0,
      );
      assert.ok(
        toggleView(directory).includes(filterCommand(join(directory, "rows"))),
      );
    }
    return { code: 130, stdout: "", stderr: "" };
  });
  await choose(rows, false, undefined, new Promise<void>(() => {}), agents);
});

test("hidden context is sanitized without changing visible labels or row identity", async () => {
  const row: Row = {
    id: "stable",
    label: "Pi",
    search: "repo\tbranch\n\x1b[31mred",
  };
  mock.method(
    commands,
    "capture",
    async (_args: string[], options?: CommandOptions) => {
      const fields = options!.input!.trimEnd().split("\t");
      assert.deepEqual(fields.slice(0, 2), [row.id, "Pi"]);
      assert.equal(fields.length, 3);
      assert.doesNotMatch(fields[2], /[\n\x1b]/);
      const result = await filterInput(options!.input!, "repo branch");
      assert.equal(result.code, 0, result.stderr);
      return { code: 0, stdout: `\n${result.stdout}`, stderr: "" };
    },
  );
  assert.equal((await choose([row]))[1], row);
});

test("filter ignores inherited UI options and treats queries as data", async () => {
  process.env.FZF_DEFAULT_OPTS = "--disabled --filter=wrong --invalid-option";
  process.env.FZF_DEFAULT_OPTS_FILE = join(root, "missing-options");
  const query = `$(touch ${join(root, "injected")})`;
  const input = `opaque\t${query}\t${query} context\n`;
  const result = await filterInput(input, query);
  assert.equal(result.code, 0, result.stderr);
  assert.equal(result.stdout, input);
  assert.ok(!existsSync(join(root, "injected")));
});

test("jump finds the best match, cycles n/N with wrap-around and stays inert outside jump mode", async () => {
  const path = join(root, "jump rows");
  writeFileSync(
    path,
    ["alpha", "beta", "alphabet", "gamma"]
      .map((n, i) => `id${i}\t${n}\t${n}\n`)
      .join(""),
  );
  const jump = async (
    which: "first" | "next" | "prev",
    query: string,
    pos: number,
    prompt = "/ ",
  ) =>
    (
      await realCapture([
        "env",
        `FZF_PROMPT=${prompt}`,
        `FZF_QUERY=${query}`,
        `FZF_POS=${pos}`,
        "bash",
        "--noprofile",
        "--norc",
        "-c",
        jumpCommand(path, which),
      ])
    ).stdout.trim();
  assert.equal(await jump("first", "bet", 1), "pos(2)");
  assert.equal(await jump("next", "alp", 1), "pos(3)");
  assert.equal(await jump("next", "alp", 3), "pos(1)");
  assert.equal(await jump("prev", "alp", 1), "pos(3)");
  assert.equal(await jump("first", "zzz", 1), "");
  assert.equal(await jump("first", "bet", 1, "? "), "");
});

test("filter reports missing row files rather than treating them as no matches", async () => {
  const result = await realCapture([
    "bash",
    "--noprofile",
    "--norc",
    "-c",
    filterCommand(join(root, "missing")).replace("{q}", "''"),
  ]);
  assert.equal(result.code, 2);
  assert.match(result.stderr, /missing/);
});

test("non-agent failure is not hidden by working agent", async () => {
  fake.sessions.set("mixed", [
    pane(1, root, {
      program_status: [{ app: "pi" }],
      attention: { status: "Working", source: "ProgramStatus" },
    }),
    pane(2, root, { attention: { status: "Failed", seen: false } }),
  ]);
  const catalog = await new Catalog().discover();
  assert.deepEqual(
    new Set(catalog.targets.map((t) => t.pane)),
    new Set([1, 2]),
  );
  assert.match(
    // Non-repo panes group under their session, which surfaces the worst child status.
    rowStatus(
      catalog.rows.find((r) => r.kind === "session" && r.session === "mixed")!,
    ),
    /failed/,
  );
});

test("CLI failures are not an empty inventory", async () => {
  mock.method(commands, "capture", async () => ({
    code: 1,
    stdout: "",
    stderr: "permission denied",
  }));
  await assert.rejects(sessionNames(), /permission denied/);
  mock.method(commands, "capture", async () => ({
    code: 2,
    stdout: "",
    stderr: "invalid fzf flag",
  }));
  await assert.rejects(choose([{ id: "a", label: "one" }]), /invalid fzf flag/);
});

function pr(
  number: number,
  headRefName = "main",
  extra: Record<string, unknown> = {},
) {
  return {
    number,
    headRefName,
    title: "Fixture PR",
    state: "OPEN",
    isDraft: false,
    updatedAt: "2026-01-01T00:00:00Z",
    headRepository: { nameWithOwner: "owner/repo" },
    ...extra,
  };
}
function connection(nodes: unknown[], hasNextPage = false) {
  return { nodes, pageInfo: { hasNextPage } };
}
async function enrichGithub() {
  const catalog = await new Catalog().discover();
  await loadGithub(catalog.repos, catalog.rows);
}
async function githubCatalog() {
  const path = await repo();
  await git(path, "remote", "add", "origin", "git@github.com:owner/repo.git");
  fake.dirs = [path];
  return { path, catalog: await new Catalog().discover() };
}

test("GitHub remotes are parsed without accepting other hosts, credentials or unsafe paths", () => {
  for (const url of [
    "https://github.com/Owner/Repo.git",
    "git@github.com:Owner/Repo.git",
    "ssh://git@github.com/Owner/Repo",
    "https://github.com/Owner/Repo/",
    "ssh://git@github.com:22/Owner/Repo.git",
  ])
    assert.equal(githubRepository(url), "Owner/Repo");
  for (const url of [
    "https://gitlab.com/a/b",
    "https://github.com.evil/a/b",
    "https://token@github.com/a/b",
    "/local/repo",
    "https://github.com/a/..",
    "https://github.com/a/b?secret=x",
    "https://github.com/a/b\n",
  ])
    assert.equal(githubRepository(url), null);
});

test("PR lookup batches worktrees and fork parents, matching both repository and remote branch", async () => {
  const { path } = await githubCatalog(),
    tree = join(root, "feature");
  await git(path, "worktree", "add", "-b", "local-name", tree);
  await git(path, "config", "branch.local-name.remote", "origin");
  await git(
    path,
    "config",
    "branch.local-name.merge",
    "refs/heads/remote-name",
  );
  const catalog = await new Catalog().discover(),
    identities = catalog.rows.map((r) => r.id);
  fake.githubResponses = [
    {
      data: {
        repository: {
          nameWithOwner: "owner/repo",
          b0: connection([]),
          b1: connection([]),
          parent: {
            nameWithOwner: "upstream/repo",
            b0: connection([
              pr(9, "main", {
                headRepository: { nameWithOwner: "other/repo" },
              }),
            ]),
            b1: connection([
              pr(42, "remote-name", {
                title: "Safe\x1b]0;bad\x07\nTitle",
                isDraft: true,
              }),
            ]),
          },
        },
      },
    },
  ];
  await loadGithub(catalog.repos, catalog.rows);
  assert.deepEqual(
    catalog.rows.map((r) => r.id),
    identities,
  );
  assert.equal(fake.calls.filter((c) => c[0] === "gh").length, 1);
  const row = catalog.rows.find((r) => r.path === tree)!;
  assert.equal(row.pullRequests![0].repository, "upstream/repo");
  assert.match(renderRow(row), / #42/);
  assert.match(renderRow(row, false), /^  ├─  #42 local-name/);
  assert.match(
    rowPreview(row),
    /https:\/\/github.com\/upstream\/repo\/pull\/42/,
  );
  assert.doesNotMatch(rowPreview(row), /[\x1b\x07]/);
  assert.deepEqual(
    catalog.rows.find((r) => r.kind === "worktree" && r.branch === "main")!
      .pullRequests,
    [],
  );
  assert.deepEqual(fake.mutations(), []);
});

test("all matching open PRs win over closed history and badge colors preserve lifecycle", async () => {
  const { catalog } = await githubCatalog();
  fake.githubResponses = [
    {
      data: {
        repository: {
          nameWithOwner: "owner/repo",
          b0: connection([
            pr(8, "main", {
              state: "CLOSED",
              updatedAt: "2026-02-01T00:00:00Z",
            }),
            pr(7),
            pr(6, "main", { isDraft: true }),
          ]),
          parent: null,
        },
      },
    },
  ];
  await loadGithub(catalog.repos, catalog.rows);
  const row = catalog.rows.find((r) => r.kind === "worktree")!;
  assert.deepEqual(
    row.pullRequests!.map((pr) => pr.number),
    [7, 6],
  );
  assert.match(renderRow(row), /\x1b\[32m #7 /);
  assert.match(renderRow(row), /\x1b\[2m #6 /);
  assert.match(renderRow(row, false), /^  ├─  #7  #6 main/);
  for (const [state, color, glyph] of [
    ["MERGED", "35", ""],
    ["CLOSED", "31", ""],
  ]) {
    row.pullRequests = [
      {
        repository: "owner/repo",
        number: 1,
        title: "fixture",
        state,
        isDraft: false,
      },
    ];
    assert.ok(renderRow(row).includes(`\x1b[${color}m${glyph} #1 `));
    assert.doesNotMatch(renderRow(row, false), /\x1b/);
  }
});

test("latest merged PR is selected across the fork and parent when none remain open", async () => {
  const { catalog } = await githubCatalog();
  fake.githubResponses = [
    {
      data: {
        repository: {
          nameWithOwner: "owner/repo",
          b0: connection([pr(2, "main", { state: "CLOSED" })]),
          parent: {
            nameWithOwner: "upstream/repo",
            b0: connection([
              pr(3, "main", {
                state: "MERGED",
                updatedAt: "2026-03-01T00:00:00Z",
              }),
            ]),
          },
        },
      },
    },
  ];
  await loadGithub(catalog.repos, catalog.rows);
  assert.equal(
    catalog.rows.find((r) => r.kind === "worktree")!.pullRequests![0].number,
    3,
  );
});

test("metadata refreshes replace preview data instead of appending stale text", async () => {
  const { catalog } = await githubCatalog();
  const row = catalog.rows.find((r) => r.kind === "worktree")!;
  for (const number of [1, 2]) {
    fake.githubResponses = [
      {
        data: {
          repository: {
            nameWithOwner: "owner/repo",
            b0: connection([pr(number)]),
          },
        },
      },
    ];
    await loadGithub(catalog.repos, catalog.rows);
    assert.equal([...rowPreview(row).matchAll(/GitHub:/g)].length, 1);
    assert.match(rowPreview(row), new RegExp("PR #" + number));
  }
  assert.doesNotMatch(rowPreview(row), /PR #1/);
  row.display!.name = "renamed";
  assert.match(rowLabel(row), /renamed/);
  assert.match(renderRow(row), /renamed/);
});

test("failed, malformed and truncated GitHub responses do not imply no PR", async () => {
  const { path } = await githubCatalog();
  for (const response of [
    null,
    {},
    { errors: [{ message: "rate limited" }] },
    {
      data: {
        repository: {
          nameWithOwner: "owner/repo",
          b0: connection([pr(1)], true),
        },
      },
    },
  ]) {
    const catalog = await new Catalog().discover();
    fake.githubResponses = [response];
    await loadGithub(catalog.repos, catalog.rows);
    const row = catalog.rows.find((r) => r.kind === "worktree")!;
    assert.deepEqual(row.pullRequests, []);
    assert.match(rowPreview(row), /unavailable or incomplete/);
    assert.equal(row.path, path);
    assert.deepEqual(fake.mutations(), []);
  }
});

test("push remote takes precedence and detached/non-GitHub checkouts do not query GitHub", async () => {
  const { path } = await githubCatalog();
  await git(
    path,
    "remote",
    "add",
    "upstream",
    "https://github.com/upstream/repo.git",
  );
  await git(path, "config", "branch.main.remote", "upstream");
  await git(path, "config", "branch.main.pushRemote", "origin");
  await git(path, "config", "remote.origin.pushurl", "fixture:owner/repo.git");
  await git(path, "config", "url.https://github.com/.insteadOf", "fixture:");
  fake.githubResponses = [
    {
      data: { repository: { nameWithOwner: "owner/repo", b0: connection([]) } },
    },
  ];
  await enrichGithub();
  assert.ok(
    fake.calls
      .find((c) => c[0] === "gh")!
      .at(-1)!
      .includes('owner:"owner"'),
  );
  const before = fake.calls.filter((c) => c[0] === "gh").length;
  await git(path, "config", "--unset", "remote.origin.pushurl");
  await git(
    path,
    "remote",
    "set-url",
    "origin",
    "https://gitlab.com/owner/repo.git",
  );
  await enrichGithub();
  await git(path, "checkout", "--detach");
  await enrichGithub();
  assert.equal(fake.calls.filter((c) => c[0] === "gh").length, before);
});

test("preview reports ahead/behind from local refs without fetching and detects checkout changes", async () => {
  const path = await repo();
  assert.match(await gitPreview(path, "main"), /no available upstream/);
  await git(path, "branch", "upstream");
  await git(path, "branch", "--set-upstream-to=upstream", "main");
  assert.match(await gitPreview(path, "main"), /↑ 0 ahead · ↓ 0 behind/);
  await git(
    path,
    "-c",
    "user.name=Fixture",
    "-c",
    "user.email=fixture@example.invalid",
    "commit",
    "--allow-empty",
    "-m",
    "ahead",
  );
  assert.match(await gitPreview(path, "main"), /↑ 1 ahead · ↓ 0 behind/);
  await git(path, "checkout", "upstream");
  await git(
    path,
    "-c",
    "user.name=Fixture",
    "-c",
    "user.email=fixture@example.invalid",
    "commit",
    "--allow-empty",
    "-m",
    "behind",
  );
  await git(path, "checkout", "main");
  assert.match(await gitPreview(path, "main"), /↑ 1 ahead · ↓ 1 behind/);
  assert.match(await gitPreview(path, "old-name"), /checkout changed/);
  assert.ok(!fake.calls.some((c) => c.includes("fetch")));
});

test("CI preview distinguishes passing, failed, pending, absent and unavailable checks", async () => {
  const pull = {
    repository: "owner/repo",
    number: 42,
    title: "test",
    state: "OPEN",
    isDraft: false,
  };
  for (const [state, expected] of [
    ["SUCCESS", "✓ passing"],
    ["FAILURE", "✗ failed"],
    ["ERROR", "✗ failed"],
    ["PENDING", "◐ pending"],
    ["EXPECTED", "◐ pending"],
    ["OTHER", "? unknown"],
    [null, "no checks reported"],
  ]) {
    fake.githubResponses = [
      {
        data: {
          r0: {
            pullRequest: {
              commits: {
                nodes: [
                  { commit: { statusCheckRollup: state ? { state } : null } },
                ],
              },
            },
          },
        },
      },
    ];
    assert.ok((await pullRequestPreview([pull])).includes(expected!));
  }
  fake.githubResponses = [null];
  assert.match(await pullRequestPreview([pull]), /unavailable/);
  assert.equal(await pullRequestPreview([]), "");
});

test("fzf picker does not open a preview pane", async () => {
  const path = await repo(),
    catalog = new Catalog();
  const row = catalog.addRow("worktree", {
    label: "test",
    path,
    branch: "main",
    pullRequests: [
      {
        repository: "owner/repo",
        number: 42,
        title: "fixture",
        state: "OPEN",
        isDraft: false,
      },
    ],
  });
  mock.method(
    commands,
    "capture",
    async (args: string[], options?: CommandOptions) => {
      if (args[0] === "fzf") assert.ok(!args.includes("--preview"));
      return fake.capture(args, options);
    },
  );
  fake.picks = [["", row.id]];
  assert.equal((await choose([row]))[1], row);
  assert.ok(!fake.calls.some((c) => c[0] === "gh"));
  assert.ok(!fake.calls.some((c) => c[0] === "zellij"));
});

test(
  "live PR updates atomically refresh only the active view with stable IDs",
  { timeout: 5000 },
  async () => {
    process.env.FZF_API_KEY = "fixture-key";
    const row: Row = {
      id: "stable",
      label: "main",
      kind: "worktree",
      path: root,
      branch: "main",
      open: true,
      preview: "original",
      display: { prefix: "", name: "main", detail: root },
    };
    let finish!: () => void;
    const metadata = new Promise<void>((resolve) => {
      finish = resolve;
    });
    let received!: (body: string) => void;
    const posted = new Promise<string>((resolve) => {
      received = resolve;
    });
    let apiKey: string | string[] | undefined;
    const server = createServer((req, res) => {
      apiKey = req.headers["x-api-key"];
      let body = "";
      req.on("data", (chunk) => {
        body += chunk;
      });
      req.on("end", () => {
        res.end("ok");
        received(body);
      });
    });
    const directories: string[] = [];
    mock.method(
      commands,
      "capture",
      async (args: string[], options?: CommandOptions) => {
        assert.equal(args[0], "fzf");
        assert.ok(args.includes("--track") && args.includes("--id-nth=1"));
        const socket = args
          .find((arg) => arg.startsWith("--listen="))!
          .slice("--listen=".length);
        const directory = dirname(socket);
        directories.push(directory);
        assert.equal(statSync(directory).mode & 0o777, 0o700);
        assert.doesNotMatch(options!.input!, /#42/);
        if (directories.length === 1)
          return { code: 130, stdout: "", stderr: "" };
        await new Promise<void>((resolve) => server.listen(socket, resolve));
        toggleView(directory);
        row.pullRequests = [
          {
            repository: "owner/repo",
            number: 42,
            title: "ready",
            state: "OPEN",
            isDraft: false,
          },
        ];
        row.preview = "PR title and URL ready";
        finish();
        const action = await posted;
        assert.equal(apiKey, "fixture-key");
        assert.equal(
          action,
          `refresh-preview+reload-sync:${filterCommand(join(directory, "rows"))}`,
        );
        assert.ok(action.includes(directory));
        assert.ok(!existsSync(directories[0]));
        const snapshot = JSON.parse(
          readFileSync(join(directory, "preview.json"), "utf8"),
        );
        assert.equal(snapshot.stable.text, row.preview);
        assert.equal(snapshot.stable.pullRequests[0].number, 42);
        assert.equal(snapshot.stable.identity, undefined);
        assert.equal(readlinkSync(join(directory, "rows")), "agents");
        assert.equal(readFileSync(join(directory, "rows"), "utf8"), "");
        toggleView(directory);
        const input = readFileSync(join(directory, "rows"), "utf8");
        assert.match(input, /^stable\t/);
        assert.match(input, / #42/);
        assert.ok(
          !readdirSync(directory).some((name) => name.endsWith(".tmp")),
        );
        return { code: 0, stdout: "\n" + input, stderr: "" };
      },
    );
    try {
      assert.equal(
        (await choose([row], false, undefined, metadata, []))[0],
        "cancel",
      );
      assert.equal(
        (await choose([row], false, undefined, metadata, []))[1],
        row,
      );
      assert.ok(directories.every((directory) => !existsSync(directory)));
    } finally {
      server.closeAllConnections();
      await new Promise<void>((resolve) => server.close(() => resolve()));
    }
  },
);

test("closing a picker does not wait for metadata or recreate its files on late completion", async () => {
  let finish!: () => void,
    directory = "";
  const metadata = new Promise<void>((resolve) => {
    finish = resolve;
  });
  const warnings = mock.method(console, "error", () => {});
  mock.method(commands, "capture", async (args: string[]) => {
    directory = dirname(
      args
        .find((arg) => arg.startsWith("--listen="))!
        .slice("--listen=".length),
    );
    return { code: 130, stdout: "", stderr: "" };
  });
  assert.equal(
    (
      await choose([{ id: "one", label: "one" }], false, undefined, metadata)
    )[0],
    "cancel",
  );
  assert.ok(!existsSync(directory));
  finish();
  await metadata;
  await sleep(0);
  assert.ok(!existsSync(directory));
  assert.equal(warnings.mock.calls.length, 0);
});

for (const cancel of [false, true]) {
  test(
    `${cancel ? "cancellation" : "navigation"} proceeds before GitHub completes and aborts its request`,
    { timeout: 5000 },
    async () => {
      const { path } = await githubCatalog();
      const name = await newSessionName(path);
      await source(name);
      fake.sessions.get(name)!.push(pane(2, path));
      let opened = false,
        cancelled = false,
        started!: () => void;
      const querying = new Promise<void>((resolve) => {
        started = resolve;
      });
      mock.method(
        commands,
        "capture",
        async (args: string[], options?: CommandOptions) => {
          if (args[0] === "fzf") {
            opened = true;
            await querying;
          }
          if (args[0] === "gh") {
            assert.equal(opened, true);
            assert.ok(options?.signal && !options.signal.aborted);
            return new Promise<CommandResult>((resolve) => {
              options.signal!.addEventListener(
                "abort",
                () => {
                  cancelled = true;
                  resolve({
                    code: 1,
                    stdout: "",
                    stderr: "cancelled fixture request",
                  });
                },
                { once: true },
              );
              started();
            });
          }
          return fake.capture(args, options);
        },
      );
      fake.picks = cancel ? [null] : [["", "⎇ main"]];
      await main([]);
      assert.equal(cancelled, true);
      assert.ok(
        fake.mutations().every((args) => args.includes("hide-floating-panes")),
      );
      assert.equal(
        lastVisit({
          id: "checkout",
          label: "checkout",
          kind: "worktree",
          path,
        }) > 0,
        !cancel,
      );
    },
  );
}

test("Ctrl-R cancels the old enrichment before starting another catalog", async () => {
  await githubCatalog();
  await source();
  const signals: AbortSignal[] = [];
  let started!: () => void;
  let querying = new Promise<void>((resolve) => {
    started = resolve;
  });
  mock.method(
    commands,
    "capture",
    async (args: string[], options?: CommandOptions) => {
      if (args[0] === "gh") {
        const signal = options!.signal!;
        assert.ok(signals.every((previous) => previous.aborted));
        signals.push(signal);
        started();
        return new Promise<CommandResult>((resolve) => {
          signal.addEventListener(
            "abort",
            () => resolve({ code: 1, stdout: "", stderr: "cancelled" }),
            { once: true },
          );
        });
      }
      if (args[0] === "fzf") {
        await querying;
        querying = new Promise<void>((resolve) => {
          started = resolve;
        });
      }
      return fake.capture(args, options);
    },
  );
  fake.picks = [["ctrl-r", "⎇ main"], null];
  await main([]);
  assert.equal(signals.length, 2);
  assert.ok(signals.every((signal) => signal.aborted));
});

test("subprocess cancellation settles without waiting for the command timeout", async () => {
  const controller = new AbortController();
  const pending = realCapture(
    [process.execPath, "-e", "setInterval(() => {}, 1000)"],
    { signal: controller.signal, timeout: 10000 },
  );
  controller.abort();
  const result = await pending;
  assert.equal((result.error as NodeJS.ErrnoException)?.code, "ABORT_ERR");
});

test("plain list remains offline and GitHub failure does not prevent exact navigation", async () => {
  const { path } = await githubCatalog();
  mock.method(console, "log", () => {});
  await main(["--list"]);
  assert.ok(!fake.calls.some((c) => c[0] === "gh"));
  const name = await newSessionName(path);
  await source(name);
  fake.sessions.get(name)!.push(pane(2, path));
  fake.githubResponses = [null];
  let failed!: () => void;
  const failure = new Promise<void>((resolve) => {
    failed = resolve;
  });
  mock.method(
    commands,
    "capture",
    async (args: string[], options?: CommandOptions) => {
      if (args[0] === "fzf") await failure;
      const result = await fake.capture(args, options);
      if (args[0] === "gh") failed();
      return result;
    },
  );
  fake.picks = [["", "⎇ main"]];
  await main([]);
  assert.ok(fake.calls.some((args) => args[0] === "gh"));
  assert.ok(fake.mutations().every((c) => c.includes("hide-floating-panes")));
});

test("path and row hashes match the Python version, including Unicode", () => {
  assert.equal(key("repo", "/tmp/a b", null, null), "86befa92d870af3b");
  assert.equal(key("agent", "/tmp/é/🦊", "name", 2), "8c6295d55ad98e57");
  assert.equal(key("/tmp/space repo"), "994590bfda5a19ad");
  assert.equal(key("/tmp/仓库"), "10982b14bd14885d");
});

test("symlinked checkout has the same session identity", async () => {
  const path = await repo();
  const alias = join(root, "alias");
  symlinkSync(path, alias);
  const catalog = new Catalog();
  assert.equal(await catalog.locate(alias), path);
  assert.equal(await newSessionName(path), await newSessionName(alias));
});

test("terminal spawn failures are reported and released", async () => {
  const row = target();
  let released = false;
  fake.launchHandler = () => ({
    poll: () => ({ code: null, error: new Error("missing terminal") }),
    wait: async () => ({ code: null }),
    release: () => {
      released = true;
    },
  });
  await assert.rejects(navigation(row, null), /Terminal exited/);
  assert.ok(released);
});

test("dmenu child is released without waiting for its window to close", async () => {
  const row = target();
  let released = false;
  fake.launchHandler = (args, options) => {
    assert.equal(args[0], "kitty");
    assert.equal(options.detached, true);
    fake.clients.set(row.session!, 1);
    return {
      poll: () => undefined,
      wait: async () => {
        assert.fail("must not wait for desktop window exit");
      },
      release: () => {
        released = true;
      },
    };
  };
  await navigation(row, null, true);
  assert.ok(released);
});

test("missing executable is a command failure, not a stdin exception", async () => {
  const result = await realCapture([join(root, "missing-executable")]);
  assert.equal(result.code, null);
  assert.match(result.error!.message, /ENOENT/);
});

test(
  "Ctrl-C forwards to fzf and cleans up only the fixture picker",
  { timeout: 10000 },
  async () => {
    const bin = join(root, "bin"),
      ready = join(root, "ready"),
      hidden = join(root, "hidden");
    mkdirSync(bin);
    const executable = (name: string, text: string) =>
      writeFileSync(join(bin, name), `#!${process.execPath}\n${text}`, {
        mode: 0o755,
      });
    const entries = [
      pane(9, root, { is_floating: true, title: "zs" }),
      pane(1, root),
    ];
    executable(
      "zellij",
      `
    const fs = require('node:fs'), args = process.argv.slice(2);
    if (args.includes('list-sessions')) console.log('source');
    else if (args.includes('list-panes')) console.log(${JSON.stringify(JSON.stringify(entries))});
    else if (args.includes('list-clients')) console.log('CLIENT_ID ZELLIJ_PANE_ID\\n0 terminal_9');
    else if (args.includes('hide-floating-panes')) fs.writeFileSync(${JSON.stringify(hidden)}, args.at(-1));
    else process.exit(99);
  `,
    );
    executable("zoxide", "process.exit(0);");
    executable(
      "fzf",
      `require('node:fs').writeFileSync(${JSON.stringify(ready)}, 'ready'); setInterval(() => {}, 1000);`,
    );
    const child = spawn(
      process.execPath,
      [
        "--experimental-strip-types",
        fileURLToPath(new URL("main.ts", import.meta.url)),
      ],
      {
        cwd: root,
        env: {
          ...process.env,
          PATH: `${bin}:${process.env.PATH}`,
          ZELLIJ_SESSION_NAME: "source",
          ZELLIJ_PANE_ID: "9",
        },
        stdio: ["ignore", "pipe", "pipe"],
        detached: true,
      },
    );
    let stderr = "";
    child.stderr!.on("data", (chunk) => {
      stderr += chunk;
    });
    const exit = new Promise<number | null>((done, reject) => {
      child.once("error", reject);
      child.once("exit", done);
    });
    try {
      const deadline = performance.now() + 5000;
      while (
        !existsSync(ready) &&
        performance.now() < deadline &&
        child.exitCode === null
      )
        await sleep(20);
      assert.ok(existsSync(ready), stderr);
      child.kill("SIGINT");
      assert.equal(await exit, 130, stderr);
      assert.equal(readFileSync(hidden, "utf8"), "10");
    } finally {
      // This process group contains only the disposable fixture CLI and its fake commands.
      if (child.pid) {
        try {
          process.kill(-child.pid, "SIGKILL");
        } catch (error) {
          if ((error as NodeJS.ErrnoException).code !== "ESRCH") throw error;
        }
      }
    }
  },
);

test("attention summary counts each pane once and skips idle and non-pane rows", () => {
  const rows = [
    { id: "a", kind: "agent", rank: 6 },
    { id: "a", kind: "agent", rank: 6 }, // same agent listed in the agents view
    { id: "b", kind: "workspace", rank: 6 },
    { id: "c", kind: "agent", rank: 4 },
    { id: "d", kind: "agent", rank: 0 },
    { id: "e", kind: "worktree", rank: 6 },
  ] as Row[];
  assert.equal(attentionSummary(rows, false), "● 2 needs you  ● 1 done");
  assert.equal(
    attentionSummary(rows, true),
    "\x1b[1;31m● 2 needs you\x1b[0m  \x1b[1;32m● 1 done\x1b[0m",
  );
  assert.equal(attentionSummary([], false), "");
});
