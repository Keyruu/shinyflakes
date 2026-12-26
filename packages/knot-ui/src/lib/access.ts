// Collaborators are grant records the knot keeps in the repo itself:
// collection org.tangled.graph.collaborator, rkey = the collaborator's DID.
// Adding and removing mirror Tangled web's createGrant/eraseGrant
// (web/src/lib/api/cob.ts, repoSettings.ts). Tangled web lists them through
// its appview (org.tangled.repo.listCollaborators); without one we read the
// records straight from the knot with listRecords, viewer-authorized for
// private repos.

import type { ActorIdentifier } from "@atcute/lexicons";
import { identityResolver } from "./auth.svelte.ts";
import { CREATE_RECORD, DELETE_RECORD } from "./scopes.ts";
import { allRecords, rkeyOf } from "./views.ts";
import { procedure } from "./xrpc.ts";

export const COLLABORATOR = "org.tangled.graph.collaborator";

export interface Collaborator {
  did: string;
  handle?: string;
  createdAt?: string;
}

export async function handleOf(did: string): Promise<string | undefined> {
  try {
    const { handle } = await identityResolver.resolve(did as ActorIdentifier);
    return handle === "handle.invalid" ? undefined : handle;
  } catch {
    return undefined;
  }
}

export async function listCollaborators(repo: string): Promise<Collaborator[]> {
  const records = await allRecords<{ createdAt?: string }>(repo, COLLABORATOR);
  return Promise.all(
    records.map(async (record) => {
      const did = rkeyOf(record.uri);
      return { did, createdAt: record.value.createdAt, handle: await handleOf(did) };
    }),
  );
}

/** Resolves a handle (or passes a DID through) to the DID the grant is keyed on. */
export async function resolveSubject(input: string): Promise<{ did: string; handle?: string }> {
  const trimmed = input.trim().replace(/^@/, "");
  if (!trimmed) throw new Error("Enter a handle or DID.");
  try {
    const { did, handle } = await identityResolver.resolve(trimmed as ActorIdentifier);
    return { did, handle: handle === "handle.invalid" ? undefined : handle };
  } catch (cause) {
    throw new Error(`Couldn't resolve ${trimmed}: ${cause instanceof Error ? cause.message : cause}`);
  }
}

export async function addCollaborator(repo: string, subject: string): Promise<void> {
  await procedure(CREATE_RECORD, repo, {
    collection: COLLABORATOR,
    rkey: subject,
    record: { $type: COLLABORATOR, createdAt: new Date().toISOString() },
  });
}

export async function removeCollaborator(repo: string, subject: string): Promise<void> {
  await procedure(DELETE_RECORD, repo, { collection: COLLABORATOR, rkey: subject });
}
