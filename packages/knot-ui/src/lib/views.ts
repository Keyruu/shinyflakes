// Loaders for each route. They fetch everything a page needs and return plain
// data; the components only render it.

import type { DiffStat, FileDiff } from "./diff.ts";
import { languageFor, type Language } from "./highlight.ts";
import { manifestOf, type Manifest } from "./repos.svelte.ts";
import { call, errorOf, fetchRead, isPrivate, xrpcUrl } from "./xrpc.ts";

export const isDir = (mode: string): boolean => mode.startsWith("004");
export const isSubmodule = (mode: string): boolean => mode.startsWith("016");

export interface TreeEntry {
  name: string;
  mode: string;
  size: number;
  lastCommit?: { message?: string; when?: string };
}

export interface Commit {
  hash: string;
  message: string;
  author?: { name?: string; when?: string };
  committer?: { when?: string };
}

export interface FileView {
  size: number;
  /** null for binary or oversized files */
  text: string | null;
  tooLarge: boolean;
  language: Language | null;
  /** where Raw/Download point: the knot for public repos, an object URL for private ones */
  url: string;
  /** an object URL typed for <img>, for files with an image extension */
  image: string | null;
  filename: string;
}

export interface RepoPage {
  repo: string;
  ref: string;
  path: string;
  refs: { branches: string[]; tags: string[] };
  manifest: Manifest;
  private: boolean;
  dir: boolean;
  entries: TreeEntry[];
  readme: { path: string; text: string } | null;
  file: FileView | null;
  commits: Commit[];
}

const MAX_INLINE = 512 * 1024;

async function readBlob(repo: string, ref: string, path: string): Promise<{ raw: ArrayBuffer; type: string }> {
  const res = await fetchRead("org.tangled.git.getBlob", { repo, ref, path }, repo, "*/*");
  if (!res.ok) {
    const error = await errorOf(res);
    throw new Error(error.message || `cannot read ${path}`);
  }
  return { raw: await res.arrayBuffer(), type: res.headers.get("content-type") || "application/octet-stream" };
}

const decode = (raw: ArrayBuffer): string | null => {
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(raw);
  } catch {
    return null;
  }
};

async function fileView(repo: string, ref: string, path: string): Promise<FileView> {
  const { raw, type } = await readBlob(repo, ref, path);
  const filename = path.split("/").pop() || path;
  // a private blob can't be linked to: the browser wouldn't send the token
  const url = isPrivate(repo)
    ? URL.createObjectURL(new Blob([raw], { type }))
    : xrpcUrl("org.tangled.git.getBlob", { repo, ref, path });
  const tooLarge = raw.byteLength > MAX_INLINE;
  // the knot serves octet-stream with nosniff, so even public images need a typed object URL
  const imageType = IMAGE_TYPES[extOf(path)];
  return {
    size: raw.byteLength,
    text: tooLarge ? null : decode(raw),
    tooLarge,
    language: languageFor(path),
    url,
    image: imageType ? URL.createObjectURL(new Blob([raw], { type: imageType })) : null,
    filename,
  };
}

const extOf = (path: string): string => path.slice(path.lastIndexOf(".") + 1).toLowerCase();

const IMAGE_TYPES: Record<string, string> = {
  png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp",
  avif: "image/avif", svg: "image/svg+xml", ico: "image/x-icon", bmp: "image/bmp",
};

/** An object URL for a blob, typed by its extension so images (SVG too) render. */
export async function blobObjectUrl(repo: string, ref: string, path: string): Promise<string> {
  const { raw, type } = await readBlob(repo, ref, path);
  return URL.createObjectURL(new Blob([raw], { type: IMAGE_TYPES[extOf(path)] ?? type }));
}

/** A blob as text, or null when it's binary or too large to show inline. */
export async function readText(repo: string, ref: string, path: string): Promise<string | null> {
  const { raw } = await readBlob(repo, ref, path);
  return raw.byteLength > MAX_INLINE ? null : decode(raw);
}

export interface CommitPage {
  repo: string;
  manifest: Manifest;
  commit: Commit;
  /** the revision the diff compares against; null for a root commit */
  base: string | null;
  files: FileDiff[];
  stats: DiffStat | null;
}

export async function loadCommit(repo: string, rev: string): Promise<CommitPage> {
  const [commitsOut, manifest] = await Promise.all([
    call<{ commits: Commit[] }>("org.tangled.git.listCommits", { repo, ref: rev, limit: 1 }, repo),
    manifestOf(repo),
  ]);
  const commit = commitsOut.commits[0];
  if (!commit) throw new Error(`commit ${rev} not found`);
  // first parent, as git shows it; a root commit has none, and the knot won't
  // diff against the empty tree, so there's nothing to compare it with
  const base = `${commit.hash}^`;
  try {
    const diff = await call<{ diffs: FileDiff[]; stats?: DiffStat }>(
      "org.tangled.git.getDiff",
      { repo, base, head: commit.hash },
      repo,
    );
    return { repo, manifest, commit, base, files: diff.diffs, stats: diff.stats ?? null };
  } catch (error) {
    if ((error as { error?: string }).error === "RefNotFound") {
      return { repo, manifest, commit, base: null, files: [], stats: null };
    }
    throw error;
  }
}

const README = /^readme(\.(md|markdown))?$/i;

export async function loadRepo(repo: string, refArg: string | undefined, path: string): Promise<RepoPage> {
  const [branchesOut, tagsOut, manifest] = await Promise.all([
    call<{ branches: { name: string }[]; defaultBranch?: string }>(
      "org.tangled.git.listBranches",
      { repo, limit: 100 },
      repo,
    ),
    call<{ tags: { name: string }[] }>("org.tangled.git.listTags", { repo, limit: 100 }, repo).catch(() => ({
      tags: [],
    })),
    manifestOf(repo),
  ]);
  const ref = refArg || branchesOut.defaultBranch || "HEAD";
  const refs = {
    branches: branchesOut.branches.map((branch) => branch.name),
    tags: tagsOut.tags.map((tag) => tag.name),
  };

  let mode = "0040000";
  if (path) mode = (await call<{ mode: string }>("org.tangled.git.getEntry", { repo, ref, path }, repo)).mode;
  const dir = isDir(mode);

  const [body, commitsOut] = await Promise.all([
    dir
      ? call<{ entries: TreeEntry[] }>("org.tangled.git.getTree", { repo, ref, path }, repo)
      : fileView(repo, ref, path),
    call<{ commits: Commit[] }>("org.tangled.git.listCommits", { repo, ref, limit: 20, path: path || undefined }, repo).catch(
      () => ({ commits: [] as Commit[] }),
    ),
  ]);

  const entries = dir ? (body as { entries: TreeEntry[] }).entries : [];
  let readme: RepoPage["readme"] = null;
  const readmeEntry = entries.find((entry) => !isDir(entry.mode) && README.test(entry.name));
  if (readmeEntry && readmeEntry.size <= MAX_INLINE) {
    const readmePath = path ? `${path}/${readmeEntry.name}` : readmeEntry.name;
    const text = await readBlob(repo, ref, readmePath)
      .then(({ raw }) => decode(raw))
      .catch(() => null);
    if (text !== null) readme = { path: readmePath, text };
  }

  return {
    repo,
    ref,
    path,
    refs,
    manifest,
    private: isPrivate(repo),
    dir,
    entries,
    readme,
    file: dir ? null : (body as FileView),
    commits: commitsOut.commits,
  };
}

// tickets and patches are plain atproto records in the repo the knot hosts,
// so pulls are readable without the appview
export interface Ticket {
  title?: unknown;
  body?: unknown;
  state?: string;
  targetBranch?: string;
  createdAt?: string;
  "x-tngl-editor"?: string;
}

export interface Patch {
  ticket: string;
  createdAt?: string;
  base?: { oid?: string };
  head?: { oid?: string };
  source?: { repo?: string; branch?: string };
}

interface ListedRecord<T> {
  uri: string;
  value: T;
}

export async function allRecords<T>(repo: string, collection: string): Promise<ListedRecord<T>[]> {
  const records: ListedRecord<T>[] = [];
  let cursor: string | undefined;
  do {
    const page = await call<{ records: ListedRecord<T>[]; cursor?: string }>(
      "com.atproto.repo.listRecords",
      { repo, collection, limit: 100, cursor },
      repo,
    );
    records.push(...page.records);
    cursor = page.cursor;
  } while (cursor && records.length < 500);
  return records;
}

export const rkeyOf = (uri: string): string => uri.split("/").pop() || "";

export function patchesByTicket(patches: ListedRecord<Patch>[]): Map<string, Patch[]> {
  const byTicket = new Map<string, Patch[]>();
  for (const { value } of patches) {
    const list = byTicket.get(value.ticket) ?? [];
    list.push(value);
    byTicket.set(value.ticket, list);
  }
  for (const list of byTicket.values()) list.sort((a, b) => String(a.createdAt).localeCompare(String(b.createdAt)));
  return byTicket;
}

export interface PullSummary {
  rkey: string;
  ticket: Ticket;
  patches: Patch[];
}

export async function loadPulls(repo: string): Promise<{ repo: string; manifest: Manifest; pulls: PullSummary[] }> {
  const [tickets, patches, manifest] = await Promise.all([
    allRecords<Ticket>(repo, "org.tangled.track.ticket"),
    allRecords<Patch>(repo, "org.tangled.review.patch"),
    manifestOf(repo),
  ]);
  const byTicket = patchesByTicket(patches);
  const pulls = tickets
    .map((record) => {
      const rkey = rkeyOf(record.uri);
      return { rkey, ticket: record.value, patches: byTicket.get(rkey) || [] };
    })
    .filter((pull) => pull.patches.length)
    .sort((a, b) => String(b.ticket.createdAt).localeCompare(String(a.ticket.createdAt)));
  return { repo, manifest, pulls };
}

export async function loadPull(
  repo: string,
  rkey: string,
): Promise<{ repo: string; rkey: string; manifest: Manifest; ticket: Ticket; patches: Patch[] }> {
  const [record, patches, manifest] = await Promise.all([
    call<{ value: Ticket }>("com.atproto.repo.getRecord", { repo, collection: "org.tangled.track.ticket", rkey }, repo),
    allRecords<Patch>(repo, "org.tangled.review.patch"),
    manifestOf(repo),
  ]);
  return { repo, rkey, manifest, ticket: record.value, patches: patchesByTicket(patches).get(rkey) || [] };
}
