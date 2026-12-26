import { describe, expect, it } from "vitest";
import { counts, pathOf, present, rowsOf, statusOf, type FileDiff } from "./diff.ts";

const zero = "0000000000000000000000000000000000000000";
const src = (path: string, oid = "a".repeat(40)) => ({ path, oid });

// shaped like the knot's answer for a one-line change in .gitattributes
const modified: FileDiff = {
  lhsSrc: src(".gitattributes"),
  rhsSrc: src(".gitattributes", "b".repeat(40)),
  hunks: [{ novelLhs: [7], novelRhs: [7], lines: [{ lhs: 5, rhs: 5 }, { lhs: 6, rhs: 6 }, { lhs: 7 }, { rhs: 7 }] }],
};

describe("diff", () => {
  it("tells added, deleted, renamed and modified files apart", () => {
    expect(statusOf(modified)).toBe("modified");
    expect(statusOf({ lhsSrc: src("", zero), rhsSrc: src("new.nix") })).toBe("added");
    expect(statusOf({ lhsSrc: src("old.nix"), rhsSrc: src("", zero) })).toBe("deleted");
    expect(statusOf({ lhsSrc: src("a.nix"), rhsSrc: src("b.nix") })).toBe("renamed");
    expect(pathOf({ lhsSrc: src("old.nix"), rhsSrc: src("", zero) })).toBe("old.nix");
    expect(present(src("", zero))).toBe(false);
  });

  it("counts added and removed lines", () => {
    expect(counts(modified)).toEqual({ added: 1, removed: 1 });
  });

  it("turns pairs into 1-based rows with a hunk header", () => {
    expect(rowsOf(modified)).toEqual([
      { kind: "hunk", lhs: 6, rhs: 6 },
      { kind: "context", lhs: 6, rhs: 6 },
      { kind: "context", lhs: 7, rhs: 7 },
      { kind: "removed", lhs: 8 },
      { kind: "added", rhs: 8 },
    ]);
  });

  it("starts an added file's header at line 1 on both sides", () => {
    expect(rowsOf({ hunks: [{ lines: [{ rhs: 0 }, { rhs: 1 }] }] })[0]).toEqual({ kind: "hunk", lhs: 1, rhs: 1 });
  });
});
