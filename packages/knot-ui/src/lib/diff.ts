// The knot's org.tangled.git.getDiff returns aligned line pairs, not unified
// diff text. Each hunk lists 0-based line indices: a pair with both sides is
// context, an lhs-only entry is a removed line and an rhs-only entry an added
// one. File contents aren't included; the viewer reads both blobs itself.

export interface DiffSrc {
  path: string;
  oid: string;
  size?: number;
  isBinary?: boolean;
  isSubmodule?: boolean;
}

export interface DiffHunk {
  novelLhs?: number[];
  novelRhs?: number[];
  lines: { lhs?: number; rhs?: number }[];
}

export interface FileDiff {
  lhsSrc?: DiffSrc;
  rhsSrc?: DiffSrc;
  hunks?: DiffHunk[];
}

export interface DiffStat {
  insertions: number;
  deletions: number;
  filesChanged: number;
}

/** A side that exists: deleted and added files carry an empty path and a zero oid. */
export const present = (src?: DiffSrc): src is DiffSrc => !!src && src.path !== "" && !/^0+$/.test(src.oid);

export type FileStatus = "added" | "deleted" | "modified" | "renamed";

export function statusOf(diff: FileDiff): FileStatus {
  const lhs = present(diff.lhsSrc);
  const rhs = present(diff.rhsSrc);
  if (!lhs) return "added";
  if (!rhs) return "deleted";
  return diff.lhsSrc!.path === diff.rhsSrc!.path ? "modified" : "renamed";
}

/** The path to show: the new one, or the old one for a deleted file. */
export const pathOf = (diff: FileDiff): string =>
  present(diff.rhsSrc) ? diff.rhsSrc.path : present(diff.lhsSrc) ? diff.lhsSrc.path : "";

export const isBinary = (diff: FileDiff): boolean => !!(diff.lhsSrc?.isBinary || diff.rhsSrc?.isBinary);
export const isSubmodule = (diff: FileDiff): boolean => !!(diff.lhsSrc?.isSubmodule || diff.rhsSrc?.isSubmodule);

export function counts(diff: FileDiff): { added: number; removed: number } {
  let added = 0;
  let removed = 0;
  for (const hunk of diff.hunks ?? []) {
    for (const pair of hunk.lines) {
      if (pair.lhs === undefined && pair.rhs !== undefined) added++;
      else if (pair.rhs === undefined && pair.lhs !== undefined) removed++;
    }
  }
  return { added, removed };
}

/** One rendered row; line numbers are 1-based, `index` is the 0-based line to read. */
export type Row =
  | { kind: "hunk"; lhs: number; rhs: number }
  | { kind: "context"; lhs: number; rhs: number }
  | { kind: "removed"; lhs: number }
  | { kind: "added"; rhs: number };

export function rowsOf(diff: FileDiff): Row[] {
  const rows: Row[] = [];
  for (const hunk of diff.hunks ?? []) {
    if (!hunk.lines.length) continue;
    // where the hunk starts on each side, for the @@ header
    const firstLhs = hunk.lines.find((pair) => pair.lhs !== undefined)?.lhs ?? 0;
    const firstRhs = hunk.lines.find((pair) => pair.rhs !== undefined)?.rhs ?? 0;
    rows.push({ kind: "hunk", lhs: firstLhs + 1, rhs: firstRhs + 1 });
    for (const pair of hunk.lines) {
      if (pair.lhs !== undefined && pair.rhs !== undefined) rows.push({ kind: "context", lhs: pair.lhs + 1, rhs: pair.rhs + 1 });
      else if (pair.lhs !== undefined) rows.push({ kind: "removed", lhs: pair.lhs + 1 });
      else if (pair.rhs !== undefined) rows.push({ kind: "added", rhs: pair.rhs + 1 });
    }
  }
  return rows;
}
