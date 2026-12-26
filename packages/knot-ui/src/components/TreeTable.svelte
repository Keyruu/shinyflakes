<script lang="ts">
  import { bytes, enc, firstLine, pathSuffix } from "../lib/format.ts";
  import { isDir, isSubmodule, type TreeEntry } from "../lib/views.ts";

  let { repo, gitRef, path, entries }: { repo: string; gitRef: string; path: string; entries: TreeEntry[] } =
    $props();

  const isFolder = (entry: TreeEntry) => isDir(entry.mode) || isSubmodule(entry.mode);
  const prefix = $derived(`#/r/${enc(repo)}/${enc(gitRef)}${pathSuffix(path)}`);
  const sorted = $derived(
    entries.slice().sort((a, b) => Number(isDir(b.mode)) - Number(isDir(a.mode)) || a.name.localeCompare(b.name)),
  );
</script>

{#if sorted.length}
  <table class="file-tree">
    <thead>
      <tr><th scope="col">Name</th><th scope="col" class="file-summary">Last commit</th><th scope="col" class="file-size">Size</th></tr>
    </thead>
    <tbody>
      {#each sorted as entry (entry.name)}
        <tr>
          <td>
            <span class="file-link">
              <svg class="file-icon {isFolder(entry) ? 'folder' : 'file'}" viewBox="0 0 16 16" fill="none" stroke="currentColor" aria-hidden="true">
                <path d={isFolder(entry) ? "M1 4h6v2h8v8H1z" : "M3 1h6v4h4v10H3z M9 1l4 4"} />
              </svg>
              {#if isSubmodule(entry.mode)}
                {entry.name} <span class="pill">Submodule</span>
              {:else}
                <a href="{prefix}/{enc(entry.name)}">{entry.name}</a>
              {/if}
            </span>
          </td>
          <td class="file-summary muted">{firstLine(entry.lastCommit?.message)}</td>
          <td class="file-size muted mono">{isFolder(entry) ? "" : bytes(entry.size)}</td>
        </tr>
      {/each}
    </tbody>
  </table>
{:else}
  <p class="repo-empty muted">This directory is empty.</p>
{/if}
