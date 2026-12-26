<script lang="ts">
  import { enc, firstLine } from "../lib/format.ts";
  import type { Commit } from "../lib/views.ts";
  import When from "./When.svelte";

  let { repo, commits }: { repo: string; commits: Commit[] } = $props();
</script>

{#if commits.length}
  <ul class="commits">
    {#each commits as commit (commit.hash)}
      <li>
        <a class="subject mono" title={commit.message} href="#/c/{enc(repo)}/{enc(commit.hash)}">{firstLine(commit.message)}</a>
        <span class="commit-meta muted">
          <span>{commit.author?.name || ""}</span>
          <span class="mono"><When value={commit.committer?.when || commit.author?.when} /></span>
          <a class="hash mono" href="#/c/{enc(repo)}/{enc(commit.hash)}">{commit.hash.slice(0, 8)}</a>
        </span>
      </li>
    {/each}
  </ul>
{:else}
  <p class="repo-empty muted">No commits to show.</p>
{/if}
