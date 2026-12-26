import { KNOT_DID, PROFILE_DID, PROFILE_PDS } from "./config.ts";
import { call, listSpaces } from "./xrpc.ts";

export interface Manifest {
  name?: string;
  description?: string;
  owner?: string;
}

export interface RepoSummary extends Manifest {
  did: string;
  private?: boolean;
}

interface ManifestRecord {
  declaration?: { name?: string; owner?: string };
  description?: string;
}

/** Name, description and owner from the repo's own manifest record on the knot. */
export async function manifestOf(did: string): Promise<Manifest> {
  try {
    const { records } = await call<{ records: { value: ManifestRecord }[] }>(
      "com.atproto.repo.listRecords",
      { repo: did, collection: "org.tangled.repo.manifest", limit: 1 },
      did,
    );
    const manifest = records[0]?.value;
    return {
      name: manifest?.declaration?.name,
      description: manifest?.description,
      owner: manifest?.declaration?.owner,
    };
  } catch {
    return {};
  }
}

export const repos = $state({
  items: [] as RepoSummary[],
  cursor: null as string | null,
  ready: false,
  query: "",
});

let loadingRepos: Promise<void> | undefined;

export function loadMore(): Promise<void> {
  return (loadingRepos ??= (async () => {
    const page = await call<{ repos: { did: string }[]; cursor?: string }>("com.atproto.sync.listRepos", {
      limit: 100,
      cursor: repos.cursor,
    });
    const items = await Promise.all(
      page.repos
        .filter(({ did }) => did !== KNOT_DID)
        .map(async ({ did }) => ({ did, ...(await manifestOf(did)) })),
    );
    repos.items.push(...items);
    repos.cursor = page.cursor || null;
    repos.ready = true;
  })().finally(() => {
    loadingRepos = undefined;
  }));
}

let profilePins: Promise<string[]> | undefined;

export function loadProfilePins(): Promise<string[]> {
  return (profilePins ??= (async () => {
    const params = new URLSearchParams({
      repo: PROFILE_DID,
      collection: "org.tangled.actor.profile",
      rkey: "self",
    });
    try {
      const response = await fetch(`${PROFILE_PDS}/xrpc/com.atproto.repo.getRecord?${params}`, {
        credentials: "omit",
        signal: AbortSignal.timeout(3500),
      });
      if (!response.ok) return [];
      const { value } = (await response.json()) as { value?: { pinnedRepositories?: unknown } };
      const pins = value?.pinnedRepositories;
      return Array.isArray(pins) ? [...new Set(pins.map(String))] : [];
    } catch {
      // Profile lookup is optional; the local repo list must still work.
      return [];
    }
  })());
}

/** The signed-in viewer's private repos, from the knot's listSpaces. */
export const spaces = $state({
  viewer: null as string | null,
  items: [] as RepoSummary[],
  error: "",
});

let loadingSpaces: Promise<void> | undefined;

export function loadSpaces(viewer: string): Promise<void> {
  if (spaces.viewer === viewer && !spaces.error) return loadingSpaces ?? Promise.resolve();
  spaces.viewer = viewer;
  spaces.items = [];
  spaces.error = "";
  return (loadingSpaces = (async () => {
    try {
      const dids = await listSpaces();
      const items = await Promise.all(
        dids.map(async (did) => ({ did, private: true, ...(await manifestOf(did)) })),
      );
      if (spaces.viewer === viewer) spaces.items = items;
    } catch (cause) {
      if (spaces.viewer === viewer) {
        spaces.error = `Couldn't list your private repos: ${cause instanceof Error ? cause.message : cause}`;
      }
    }
  })());
}

export function forgetSpaces(): void {
  spaces.viewer = null;
  spaces.items = [];
  spaces.error = "";
  loadingSpaces = undefined;
}
