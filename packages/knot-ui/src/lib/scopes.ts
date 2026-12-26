// Every knot method the UI mints service auth for. The OAuth client metadata
// must grant each one as `rpc:<nsid>?aud=*` (checked by scopes.test.ts):
// repo DIDs are only known after sign-in, so a fixed audience can't cover
// them, which is also why Tangled web asks for `aud=*` on its knot methods
// (web/src/lib/oauth-client-metadata.ts upstream).
export const KNOT_READS = [
  "org.tangled.git.listBranches",
  "org.tangled.git.listTags",
  "org.tangled.git.getEntry",
  "org.tangled.git.getTree",
  "org.tangled.git.getBlob",
  "org.tangled.git.listCommits",
  "org.tangled.git.getDiff",
  "com.atproto.repo.listRecords",
  "com.atproto.repo.getRecord",
] as const;

export const LIST_SPACES = "org.tangled.space.listSpaces";
export const CREATE_RECORD = "com.atproto.repo.createRecord";
export const DELETE_RECORD = "com.atproto.repo.deleteRecord";

export const KNOT_METHODS = [LIST_SPACES, ...KNOT_READS, CREATE_RECORD, DELETE_RECORD] as const;

export const requestedScope = (): string =>
  ["atproto", ...KNOT_METHODS.map((lxm) => `rpc:${lxm}?aud=*`)].join(" ");

/** Whether a granted scope string lets the session mint a token for `lxm` at any audience. */
export const scopeCovers = (granted: string, lxm: string): boolean =>
  granted
    .split(/\s+/)
    .some(
      (scope) =>
        scope === "transition:generic" ||
        scope === `rpc:${lxm}?aud=*` ||
        (scope.startsWith("rpc?") &&
          new URLSearchParams(scope.slice(4)).getAll("aud").includes("*") &&
          new URLSearchParams(scope.slice(4)).getAll("lxm").includes(lxm)),
    );

export class MissingGrant extends Error {
  constructor(readonly lxm: string) {
    super(`This session isn't allowed to call ${lxm}. Sign out and sign in again to grant it.`);
    this.name = "MissingGrant";
  }
}
