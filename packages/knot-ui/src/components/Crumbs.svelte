<script lang="ts">
  import { enc } from "../lib/format.ts";

  let { repo, gitRef, path }: { repo: string; gitRef: string; path: string } = $props();
  const base = $derived(`#/r/${enc(repo)}/${enc(gitRef)}`);
  const parts = $derived(path ? path.split("/").filter(Boolean) : []);
</script>

<nav class="crumbs" aria-label="File path">
  <a href={base}>Root</a>
  {#each parts as part, index (index)}
    <span class="crumb-sep" aria-hidden="true">/</span>
    <a href="{base}/{parts.slice(0, index + 1).map(enc).join('/')}">{part}</a>
  {/each}
</nav>
