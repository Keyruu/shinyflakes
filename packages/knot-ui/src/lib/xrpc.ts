// Same-origin XRPC against the knot. Calls go out anonymously unless a viewer
// is signed in and the repo is private (or answers RepoNotFound, which is how
// the knot hides a private repo from anonymous readers). Then the call is
// retried with a service-auth JWT minted by the viewer's PDS: aud = the repo
// DID and lxm = the method, as Tangled web's knotQuery does
// (web/src/lib/api/_request.ts upstream). The knot accepts such read tokens
// until they expire, so they are cached per (aud, lxm).

import { KNOT_DID } from "./config.ts";
import { LIST_SPACES } from "./scopes.ts";

export const XRPC = "/xrpc/";

export type Params = Record<string, string | number | boolean | undefined | null>;

export class XrpcError extends Error {
  constructor(
    readonly status: number,
    readonly error: string | undefined,
    message: string,
  ) {
    super(message);
    this.name = "XrpcError";
  }
}

/** Mints a service-auth JWT for `aud`/`lxm` through the viewer's PDS. */
export type Mint = (aud: string, lxm: string) => Promise<string>;

export interface Viewer {
  did: string;
  mint: Mint;
}

let viewer: Viewer | null = null;
const privateRepos = new Set<string>();
const tokens = new Map<string, { token: string; until: number }>();
// tokens are minted for 60s; leave headroom for clock skew and slow requests
const TOKEN_REUSE_MS = 40_000;

export const setViewer = (next: Viewer | null): void => {
  viewer = next;
  tokens.clear();
  privateRepos.clear();
};

export const currentViewer = (): Viewer | null => viewer;

export const markPrivate = (did: string): void => {
  privateRepos.add(did);
};

export const isPrivate = (did: string): boolean => privateRepos.has(did);

const query = (params: Params): string => {
  const search = new URLSearchParams();
  for (const [key, value] of Object.entries(params)) {
    if (value !== undefined && value !== null) search.set(key, String(value));
  }
  const text = search.toString();
  return text ? `?${text}` : "";
};

export const xrpcUrl = (method: string, params: Params = {}): string => XRPC + method + query(params);

export const errorOf = async (res: Response): Promise<XrpcError> => {
  const body = (await res.json().catch(() => ({}))) as { error?: string; message?: string };
  return new XrpcError(
    res.status,
    body.error,
    body.message || body.error || `${res.status} ${res.statusText}`,
  );
};

const reusableToken = async (aud: string, lxm: string): Promise<string> => {
  if (!viewer) throw new XrpcError(401, "AuthRequired", "Sign in to see this.");
  const key = `${viewer.did} ${aud} ${lxm}`;
  const cached = tokens.get(key);
  if (cached && cached.until > Date.now()) return cached.token;
  const token = await viewer.mint(aud, lxm);
  tokens.set(key, { token, until: Date.now() + TOKEN_REUSE_MS });
  return token;
};

const send = (url: string, accept: string, token?: string): Promise<Response> =>
  fetch(url, {
    headers: { accept, ...(token ? { authorization: `Bearer ${token}` } : {}) },
    // a private answer must not land in a shared or back/forward cache
    ...(token ? { cache: "no-store" as const } : {}),
  });

/**
 * GET a knot read. `repo` names the repo the call reads, so a signed-in
 * viewer can retry it with auth when the knot hides it.
 */
export async function fetchRead(
  method: string,
  params: Params,
  repo?: string,
  accept = "application/json",
): Promise<Response> {
  const url = xrpcUrl(method, params);
  const authFirst = !!(viewer && repo && privateRepos.has(repo));
  let res = await send(url, accept, authFirst ? await reusableToken(repo!, method) : undefined);
  if (!res.ok && !authFirst && viewer && repo) {
    const refused = await errorOf(res.clone());
    if (refused.error === "RepoNotFound") {
      res = await send(url, accept, await reusableToken(repo, method));
      if (res.ok) privateRepos.add(repo);
    }
  }
  return res;
}

export async function call<T>(method: string, params: Params = {}, repo?: string): Promise<T> {
  const res = await fetchRead(method, params, repo);
  if (!res.ok) throw await errorOf(res);
  return (await res.json()) as T;
}

/**
 * POST a knot procedure as the viewer. Writes take a single-use token
 * addressed to the repo, like Tangled web's knotProcedure (web/src/lib/api/cob.ts).
 */
export async function procedure<T>(method: string, repo: string, input: Record<string, unknown>): Promise<T> {
  if (!viewer) throw new XrpcError(401, "AuthRequired", "Sign in first.");
  const token = await viewer.mint(repo, method);
  const res = await fetch(XRPC + method, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      accept: "application/json",
      authorization: `Bearer ${token}`,
    },
    body: JSON.stringify({ repo, ...input }),
  });
  if (!res.ok) throw await errorOf(res);
  // a grant write answers with an empty body
  const text = await res.text();
  return (text ? JSON.parse(text) : {}) as T;
}

/**
 * Private repos the viewer can read. The token is addressed to the knot
 * itself, as in Tangled web's listSpaces (web/src/lib/api/leases.ts).
 */
export async function listSpaces(): Promise<string[]> {
  const spaces: string[] = [];
  let cursor: string | undefined;
  do {
    const token = await reusableToken(KNOT_DID, LIST_SPACES);
    const res = await send(xrpcUrl(LIST_SPACES, { limit: 100, cursor }), "application/json", token);
    if (!res.ok) throw await errorOf(res);
    const page = (await res.json()) as { cursor?: string; spaces: { uri: string }[] };
    spaces.push(...page.spaces.map((space) => space.uri));
    cursor = page.cursor;
  } while (cursor);
  for (const did of spaces) privateRepos.add(did);
  return spaces;
}
