/**
 * pi extension for the update agent. pi runs in a jail without a shell; this
 * keeps its file tools inside the mounted folders, adds a fetch tool that only
 * reaches public addresses, and a final report.
 */

import { existsSync, realpathSync, writeFileSync } from "node:fs";
import { lookup } from "node:dns/promises";
import https from "node:https";
import { BlockList, isIP } from "node:net";
import { dirname, resolve } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

const WORK = "/work";
const READABLE = [WORK, "/context", "/nixpkgs-old", "/nixpkgs-new"];
const REPORT = "/session/report.json";
const MAX_BYTES = 4 << 20;
const PAGE = 40_000;

const inside = (path: string, roots: string[]) => roots.some((r) => path === r || path.startsWith(r + "/"));

/** The path with symlinks resolved, also if its last components don't exist yet. */
function real(path: string): string {
  if (existsSync(path)) return realpathSync(path);
  const parent = dirname(path);
  return parent === path ? path : resolve(real(parent), path.slice(parent.length).replace(/^\/+/, ""));
}

const internal = new BlockList();
for (const [net, bits] of [
  ["0.0.0.0", 8], ["10.0.0.0", 8], ["100.64.0.0", 10], ["127.0.0.0", 8], ["169.254.0.0", 16], ["172.16.0.0", 12],
  ["192.0.0.0", 24], ["192.168.0.0", 16], ["198.18.0.0", 15], ["224.0.0.0", 3],
] as const) internal.addSubnet(net, bits, "ipv4");

/** Connects to the address that was checked, so a second DNS answer can't redirect it. */
async function get(url: URL): Promise<{ status: number; location?: string; type: string; body: string }> {
  if (url.protocol !== "https:" || (url.port && url.port !== "443")) throw new Error("only https URLs on port 443");
  if (isIP(url.hostname.replace(/^\[|\]$/g, ""))) throw new Error("use a host name, not an address");
  // IPv4 only: fewer ranges to keep out
  const [address] = await lookup(url.hostname, { all: true, family: 4 });
  if (!address || internal.check(address.address, "ipv4")) throw new Error(`${url.hostname} isn't a public host`);
  // scopeless, for the rate limit; redirects come through here again
  const token = url.hostname === "api.github.com" ? process.env.GITHUB_TOKEN : undefined;
  return new Promise((done, fail) => {
    const req = https.get(
      {
        host: address.address,
        servername: url.hostname,
        path: url.pathname + url.search,
        headers: {
          host: url.hostname,
          "user-agent": "shinyflakes-update",
          "accept-encoding": "identity",
          ...(token ? { authorization: `Bearer ${token}` } : {}),
        },
        timeout: 30_000,
      },
      (res) => {
        const chunks: Buffer[] = [];
        let size = 0;
        res.on("data", (c: Buffer) => {
          size += c.length;
          if (size > MAX_BYTES) req.destroy(new Error("the page is too large"));
          else chunks.push(c);
        });
        res.on("error", fail);
        res.on("end", () =>
          done({
            status: res.statusCode ?? 0,
            location: res.headers.location,
            type: String(res.headers["content-type"] ?? ""),
            body: Buffer.concat(chunks).toString("utf8"),
          }),
        );
      },
    );
    req.on("timeout", () => req.destroy(new Error("timed out")));
    req.on("error", fail);
  });
}

function htmlToText(html: string): string {
  return html
    .replace(/<(script|style|svg|head)\b[^]*?<\/\1>/gi, "")
    .replace(/<a\b[^>]*\bhref="(https?:[^"]+)"[^>]*>([^]*?)<\/a>/gi, "$2 ($1)")
    .replace(/<\/(p|div|li|h\d|tr|pre|table)>|<br\s*\/?>/gi, "\n")
    .replace(/<[^>]+>/g, "")
    .replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&nbsp;/g, " ")
    .replace(/&amp;/g, "&")
    .replace(/[ \t]+\n/g, "\n")
    .replace(/\n{3,}/g, "\n\n");
}

const PATH_TOOLS: Record<string, string[]> = {
  read: READABLE,
  grep: READABLE,
  find: READABLE,
  ls: READABLE,
  edit: [WORK],
  write: [WORK],
};

export default function (pi: ExtensionAPI) {
  pi.on("tool_call", async (event) => {
    if (event.toolName === "fetch_url" || event.toolName === "report") return;
    const roots = PATH_TOOLS[event.toolName];
    if (!roots) return { block: true, reason: `${event.toolName} isn't available` };
    const input = event.input as { path?: unknown; file_path?: unknown };
    const given = String(input.path ?? input.file_path ?? ".").replace(/^@/, "");
    if (given.startsWith("~") || !inside(real(resolve(WORK, given)), roots)) {
      return { block: true, reason: `${event.toolName} only works in ${roots.join(", ")}` };
    }
  });

  pi.registerTool({
    name: "fetch_url",
    label: "Fetch URL",
    description:
      "Read a public https page as text, e.g. release notes, a migration guide, or a raw file on GitHub. " +
      "Long pages come in parts; pass the offset it names to read on.",
    parameters: Type.Object({ url: Type.String(), offset: Type.Optional(Type.Number()) }),
    async execute(_id, { url, offset = 0 }) {
      let target = new URL(url);
      let res = await get(target);
      for (let i = 0; i < 5 && res.status >= 300 && res.status < 400 && res.location; i++) {
        target = new URL(res.location, target);
        res = await get(target);
      }
      if (res.status !== 200) throw new Error(`${target}: HTTP ${res.status}`);
      const text = res.type.includes("html") ? htmlToText(res.body) : res.body;
      const rest = text.length - offset - PAGE;
      const more = rest > 0 ? `\n\n[${rest} more characters; offset ${offset + PAGE}]` : "";
      return { content: [{ type: "text", text: text.slice(offset, offset + PAGE) + more }], details: undefined };
    },
  });

  pi.registerTool({
    name: "report",
    label: "Report",
    description: "Finish with your verdict. Call it exactly once, after all edits.",
    parameters: Type.Object({
      verdict: Type.String({
        enum: ["no_change", "fixed", "needs_human", "wait_upstream"],
        description:
          "no_change: safe to merge as is. fixed: your edits make it safe to merge right away. " +
          "needs_human: something must be done or decided by hand before merging, with or without edits. " +
          "wait_upstream: only for UPSTREAM problems that no usable nixpkgs pull request fixes yet.",
      }),
      commit_subject: Type.String({ description: "Conventional commit subject for your edits, or an empty string." }),
      summary: Type.String({ description: "What the update changes for this setup and what you did, in short Markdown." }),
      before_merge: Type.Array(Type.String(), {
        description: "What a person must do before merging, in order. Any step here means needs_human. No backups, they run daily.",
      }),
      after_merge: Type.Array(Type.String(), { description: "What a person should do or check after merging, in order." }),
      nixpkgs_patches: Type.Optional(
        Type.Array(
          Type.Object({
            pin: Type.String({ enum: ["nixpkgs", "nixpkgs-small", "nixpkgs-stable"], description: "nixpkgs unless the package comes from another pin." }),
            pull: Type.Number({ description: "Number of the pull request in NixOS/nixpkgs." }),
          }),
          { description: "Pull requests to apply to nixpkgs, only for UPSTREAM problems. They are applied for you." },
        ),
      ),
    }),
    async execute(_id, params) {
      writeFileSync(REPORT, JSON.stringify(params));
      return { content: [{ type: "text", text: "Reported." }], details: undefined, terminate: true };
    },
  });
}
