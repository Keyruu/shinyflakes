/** Acts on what happens on the knot. To react to something new, add a handler here. */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { githubMirror } from "./github-mirror.mts";
import { gotify } from "./gotify.mts";
import { env, run } from "./stream.mts";

const knot = env("KNOT_URL");
const stateDir = env("STATE_DIRECTORY");

run(knot, stateDir, [
  gotify({
    knot,
    url: env("GOTIFY_URL"),
    token: readFileSync(join(env("CREDENTIALS_DIRECTORY"), "gotify"), "utf8").trim(),
    ignore: JSON.parse(env("GOTIFY_IGNORE")),
  }),
  githubMirror({ knot, stateDir, target: env("MIRROR_TARGET"), repos: JSON.parse(env("MIRROR_REPOS")) }),
]);
