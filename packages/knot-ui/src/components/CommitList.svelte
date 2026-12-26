<script lang="ts">
  import { firstLine } from "../lib/format.ts";
  import type { Commit } from "../lib/views.ts";
  import When from "./When.svelte";

  let { commits }: { commits: Commit[] } = $props();
</script>

{#if commits.length}
  <ul class="commits">
    {#each commits as commit (commit.hash)}
      <li>
        <span class="subject mono" title={commit.message}>{firstLine(commit.message)}</span>
        <span class="commit-meta muted">
          <span>{commit.author?.name || ""}</span>
          <span class="mono"><When value={commit.committer?.when || commit.author?.when} /></span>
          <code class="hash">{commit.hash.slice(0, 8)}</code>
        </span>
      </li>
    {/each}
  </ul>
{:else}
  <p class="repo-empty muted">No commits to show.</p>
{/if}
