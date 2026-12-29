/**
 * Acts on what happens on the knot: `main.mts <handler>`. To react to something
 * new, add a handler here and a service for it in ../events.nix.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { githubMirror } from "./github-mirror.mts";
import { gotify } from "./gotify.mts";
import { env, run, type Handler } from "./stream.mts";

const knot = env("KNOT_URL");
const stateDir = env("STATE_DIRECTORY");

const handlers: Record<string, () => Handler> = {
  "github-mirror": () =>
    githubMirror({ knot, stateDir, target: env("MIRROR_TARGET"), repos: JSON.parse(env("MIRROR_REPOS")) }),
  gotify: () =>
    gotify({
      knot,
      url: env("GOTIFY_URL"),
      token: readFileSync(join(env("CREDENTIALS_DIRECTORY"), "gotify"), "utf8").trim(),
      ignore: JSON.parse(env("GOTIFY_IGNORE")),
    }),
};

const name = process.argv[2];
if (!Object.hasOwn(handlers, name)) throw new Error(`unknown handler ${name}`);
run(knot, stateDir, handlers[name]());
