<script lang="ts">
  import { enc } from "../lib/format.ts";
  import type { RepoSummary } from "../lib/repos.svelte.ts";
  import { sprite } from "../lib/sprite.ts";

  let { repo, pin }: { repo: RepoSummary; pin?: { emojis: string[]; theme: string } } = $props();
  const name = $derived(repo.name || repo.did);
</script>

<li>
  <a class={pin ? "repo-card" : "repo-row"} href="#/r/{enc(repo.did)}">
    {#if pin}
      <span class="sprite-stage" data-theme={pin.theme} aria-hidden="true">
        <span class="sprites">
          {#each pin.emojis as emoji, i (i)}
            <canvas class="sprite" width="25" height="25" hidden {@attach sprite(emoji)}></canvas>
            <span class="sprite-fallback">{emoji}</span>
          {/each}
        </span>
      </span>
    {/if}
    <span class="repo-info">
      <span class="repo-title">
        <strong class="repo-name">{name}</strong>
        {#if repo.private}<span class="pill">Private</span>{/if}
        <span class="arrow" aria-hidden="true">↗</span>
      </span>
      {#if repo.description}<span class="repo-desc">{repo.description}</span>{/if}
    </span>
  </a>
</li>
