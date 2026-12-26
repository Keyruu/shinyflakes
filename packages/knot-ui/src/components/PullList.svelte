<script lang="ts">
  import { enc, short, textOf } from "../lib/format.ts";
  import type { Manifest } from "../lib/repos.svelte.ts";
  import type { PullSummary } from "../lib/views.ts";
  import When from "./When.svelte";

  let { repo, manifest, pulls }: { repo: string; manifest: Manifest; pulls: PullSummary[] } = $props();
</script>

<div class="row"><h1>{manifest.name || repo}</h1><a href="#/r/{enc(repo)}">files</a></div>
<p class="muted mono">{repo}</p>
<section class="table-scroll">
  {#if pulls.length}
    <table>
      <thead><tr><th>state</th><th>title</th><th>target</th><th>head</th><th>opened</th></tr></thead>
      <tbody>
        {#each pulls as { rkey, ticket, patches } (rkey)}
          <tr>
            <td><span class="pill">{ticket.state || "unknown"}</span></td>
            <td>
              <a href="#/p/{enc(repo)}/{enc(rkey)}">{textOf(ticket.title) || `#${rkey}`}</a>
              <div class="muted mono">#{rkey}{ticket["x-tngl-editor"] ? ` · ${ticket["x-tngl-editor"]}` : ""}</div>
            </td>
            <td class="muted mono">{ticket.targetBranch || ""}</td>
            <td class="muted mono">{short(patches[patches.length - 1].head?.oid)}</td>
            <td class="muted"><When value={ticket.createdAt} /></td>
          </tr>
        {/each}
      </tbody>
    </table>
  {:else}
    <p class="muted">no pull requests</p>
  {/if}
</section>
