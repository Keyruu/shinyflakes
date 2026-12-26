<script lang="ts">
  import CopyButton from "./CopyButton.svelte";
  import FileDiffView from "./FileDiffView.svelte";
  import When from "./When.svelte";
  import { counts, pathOf, statusOf } from "../lib/diff.ts";
  import { enc, firstLine } from "../lib/format.ts";
  import type { CommitPage } from "../lib/views.ts";

  let { page }: { page: CommitPage } = $props();

  const commit = $derived(page.commit);
  const body = $derived(commit.message.split("\n").slice(1).join("\n").trim());
  const fileCounts = $derived(page.files.map(counts));
  const stats = $derived(
    page.stats ?? {
      filesChanged: page.files.length,
      insertions: fileCounts.reduce((n, c) => n + c.added, 0),
      deletions: fileCounts.reduce((n, c) => n + c.removed, 0),
    },
  );
  // small commits open every file; big ones list them collapsed
  const openAll = $derived(page.files.length <= 25 && stats.insertions + stats.deletions <= 2500);

  function jump(index: number) {
    const el = document.getElementById(`file-${index}`) as HTMLDetailsElement | null;
    if (!el) return;
    el.open = true;
    el.scrollIntoView({ block: "start" });
  }
</script>

<div class="row">
  <a class="label" href="#/r/{enc(page.repo)}">← {page.manifest.name || page.repo}</a>
  <a class="label" href="#/r/{enc(page.repo)}/{enc(commit.hash)}">Browse files</a>
</div>

<header class="commit-head">
  <h1 class="commit-subject">{firstLine(commit.message)}</h1>
  {#if body}<pre class="commit-body">{body}</pre>{/if}
  <div class="commit-meta muted">
    <span>{commit.author?.name || "unknown"}</span>
    <span class="mono"><When value={commit.committer?.when || commit.author?.when} /></span>
    <span class="commit-hash">
      <code class="hash">{commit.hash}</code>
      <CopyButton text={commit.hash} label="commit hash" />
    </span>
    {#if page.base}<a class="label" href="#/c/{enc(page.repo)}/{enc(page.base)}">Parent</a>{/if}
  </div>
</header>

{#if !page.base}
  <p class="muted file-note">This is the first commit, so there is no parent to compare it with.</p>
{:else}
  <p class="diff-summary mono">
    {stats.filesChanged} file{stats.filesChanged === 1 ? "" : "s"} changed,
    <span class="added">+{stats.insertions}</span> <span class="removed">−{stats.deletions}</span>
  </p>

  {#if !openAll}
    <ul class="diff-files">
      {#each page.files as file, i (i)}
        <li>
          <button type="button" class="link mono" onclick={() => jump(i)}>
            <span class="diff-status {statusOf(file)}">{statusOf(file)[0].toUpperCase()}</span>
            {pathOf(file)}
          </button>
          <span class="diff-counts mono">
            {#if fileCounts[i].added}<span class="added">+{fileCounts[i].added}</span>{/if}
            {#if fileCounts[i].removed}<span class="removed">−{fileCounts[i].removed}</span>{/if}
          </span>
        </li>
      {/each}
    </ul>
  {/if}

  {#each page.files as file, i (i)}
    <FileDiffView id="file-{i}" repo={page.repo} base={page.base} head={commit.hash} diff={file} open={openAll} />
  {/each}
{/if}
