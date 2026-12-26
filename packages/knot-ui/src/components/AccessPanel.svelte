<script lang="ts">
  import { AlertDialog } from "bits-ui";
  import { addCollaborator, listCollaborators, removeCollaborator, resolveSubject, type Collaborator } from "../lib/access.ts";
  import { auth } from "../lib/auth.svelte.ts";
  import { enc } from "../lib/format.ts";
  import type { Manifest } from "../lib/repos.svelte.ts";
  import When from "./When.svelte";

  let { repo, manifest, initial }: { repo: string; manifest: Manifest; initial: Collaborator[] } = $props();

  // svelte-ignore state_referenced_locally
  let collaborators = $state(initial);
  let subject = $state("");
  let busy = $state(false);
  let error = $state("");
  let notice = $state("");
  let removing = $state<Collaborator | null>(null);

  const isOwner = $derived(auth.state.kind === "signed-in" && auth.state.did === manifest.owner);
  const message = (cause: unknown) => (cause instanceof Error ? cause.message : String(cause));

  async function refresh() {
    collaborators = await listCollaborators(repo);
  }

  async function add(event: SubmitEvent) {
    event.preventDefault();
    busy = true;
    error = "";
    notice = "";
    try {
      const target = await resolveSubject(subject);
      if (target.did === manifest.owner) throw new Error("That's the owner, who already has full access.");
      if (collaborators.some((c) => c.did === target.did)) throw new Error(`${target.handle ?? target.did} is already a collaborator.`);
      await addCollaborator(repo, target.did);
      notice = `Added ${target.handle ?? target.did}.`;
      subject = "";
      await refresh();
    } catch (cause) {
      error = message(cause);
    } finally {
      busy = false;
    }
  }

  async function confirmRemove() {
    const target = removing;
    removing = null;
    if (!target) return;
    busy = true;
    error = "";
    notice = "";
    try {
      await removeCollaborator(repo, target.did);
      notice = `Removed ${target.handle ?? target.did}.`;
      await refresh();
    } catch (cause) {
      error = message(cause);
    } finally {
      busy = false;
    }
  }
</script>

<div class="row"><h1>{manifest.name || repo}</h1><a href="#/r/{enc(repo)}">files</a></div>
<p class="muted mono">{repo}</p>
<h2>Collaborators</h2>
<p class="muted">Collaborators can push, merge and manage pull requests. Only the owner can change this list.</p>
{#if !isOwner}
  <p class="err" role="alert">Only the repo owner can change access. Sign in as the owner to edit.</p>
{/if}
<section class="table-scroll">
  {#if collaborators.length}
    <table>
      <thead><tr><th>who</th><th>added</th><th></th></tr></thead>
      <tbody>
        {#each collaborators as collaborator (collaborator.did)}
          <tr>
            <td>{collaborator.handle ? `@${collaborator.handle}` : ""}<div class="muted mono">{collaborator.did}</div></td>
            <td class="muted"><When value={collaborator.createdAt} /></td>
            <td class="file-size">
              {#if isOwner}<button type="button" disabled={busy} onclick={() => (removing = collaborator)}>Remove</button>{/if}
            </td>
          </tr>
        {/each}
      </tbody>
    </table>
  {:else}
    <p class="muted">No collaborators yet.</p>
  {/if}
</section>
{#if isOwner}
  <form class="row add-collaborator" onsubmit={add}>
    <label class="label" for="collaborator">Add by handle</label>
    <input id="collaborator" class="field" placeholder="alice.example.com" bind:value={subject} disabled={busy} required />
    <button type="submit" disabled={busy}>{busy ? "Working…" : "Add collaborator"}</button>
  </form>
{/if}
{#if error}<p class="err" role="alert">{error}</p>{/if}
{#if notice}<p class="muted" role="status">{notice}</p>{/if}

<AlertDialog.Root open={removing !== null} onOpenChange={(open) => !open && (removing = null)}>
  <AlertDialog.Portal>
    <AlertDialog.Overlay class="dialog-overlay" />
    <AlertDialog.Content class="dialog panel">
      <AlertDialog.Title class="dialog-title">Remove collaborator?</AlertDialog.Title>
      <AlertDialog.Description class="muted">
        {removing?.handle ? `@${removing.handle}` : removing?.did} loses push and merge access to {manifest.name || repo} right away.
      </AlertDialog.Description>
      <div class="row dialog-actions">
        <AlertDialog.Cancel>Cancel</AlertDialog.Cancel>
        <AlertDialog.Action onclick={confirmRemove}>Remove</AlertDialog.Action>
      </div>
    </AlertDialog.Content>
  </AlertDialog.Portal>
</AlertDialog.Root>
