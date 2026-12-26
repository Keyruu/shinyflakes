<script lang="ts">
  import { enc, short, textOf } from "../lib/format.ts";
  import type { Patch, Ticket } from "../lib/views.ts";
  import Markdown from "./Markdown.svelte";
  import When from "./When.svelte";

  let { repo, rkey, ticket, patches }: { repo: string; rkey: string; ticket: Ticket; patches: Patch[] } = $props();

  const head = $derived(patches.length ? patches[patches.length - 1].head?.oid || "" : "");
  const body = $derived(textOf(ticket.body));
  const editor = $derived(ticket["x-tngl-editor"]);
</script>

<div class="row"><h1>{textOf(ticket.title) || `#${rkey}`}</h1><span class="pill">{ticket.state || "unknown"}</span></div>
<p class="muted mono">
  #{rkey}{editor ? ` · ${editor}` : ""} · <When value={ticket.createdAt} /> · → {ticket.targetBranch || ""} · head {short(head)}
</p>
<section class="row">
  <a href="#/p/{enc(repo)}">all pulls</a><a href="#/r/{enc(repo)}">files</a><a href="#/r/{enc(repo)}/{enc(head)}">browse head</a>
</section>
{#if body}<section class="pull-body"><Markdown source={body} base={head ? { repo, ref: head, dir: "" } : undefined} /></section>{/if}
<h2>patches ({patches.length})</h2>
<section class="table-scroll">
  <table>
    <thead><tr><th>pushed</th><th>base</th><th>head</th><th>source</th></tr></thead>
    <tbody>
      {#each patches.slice().reverse() as patch, i (i)}
        <tr>
          <td class="muted"><When value={patch.createdAt} /></td>
          <td class="muted mono">{short(patch.base?.oid)}</td>
          <td class="mono"><a href="#/r/{enc(repo)}/{enc(patch.head?.oid || '')}">{short(patch.head?.oid)}</a></td>
          <td class="muted mono">{patch.source?.repo || ""}{patch.source?.branch ? ` @ ${patch.source.branch}` : ""}</td>
        </tr>
      {/each}
    </tbody>
  </table>
</section>
