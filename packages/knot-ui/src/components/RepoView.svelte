<script lang="ts">
  import { auth } from "../lib/auth.svelte.ts";
  import { enc, pathSuffix } from "../lib/format.ts";
  import type { RepoPage } from "../lib/views.ts";
  import CloneBlock from "./CloneBlock.svelte";
  import CommitList from "./CommitList.svelte";
  import Crumbs from "./Crumbs.svelte";
  import FileBody from "./FileBody.svelte";
  import Markdown from "./Markdown.svelte";
  import Picker from "./Picker.svelte";
  import TreeTable from "./TreeTable.svelte";

  let { page }: { page: RepoPage } = $props();

  const owner = $derived(
    auth.state.kind === "signed-in" && !!page.manifest.owner && auth.state.did === page.manifest.owner,
  );
  const refGroups = $derived.by(() => {
    const known = page.refs.branches.includes(page.ref) || page.refs.tags.includes(page.ref);
    const option = (name: string) => ({ value: name, label: name });
    return [
      ...(known ? [] : [{ items: [option(page.ref)] }]),
      ...(page.refs.branches.length ? [{ heading: "Branches", items: page.refs.branches.map(option) }] : []),
      ...(page.refs.tags.length ? [{ heading: "Tags", items: page.refs.tags.map(option) }] : []),
    ];
  });

  function pickRef(next: string) {
    location.hash = `#/r/${enc(page.repo)}/${enc(next)}${pathSuffix(page.path)}`;
  }
</script>

<div class="screen repo-banner">
  <a href="#/" class="label">← Repos</a>
  <h1>{page.manifest.name || page.repo}</h1>
  {#if page.manifest.description}<p>{page.manifest.description}</p>{/if}
  {#if page.private}<p><span class="pill screen-pill">Private</span></p>{/if}
</div>
<section class="repo-section" aria-labelledby="files-heading">
  <div class="repo-toolbar">
    <div class="row">
      <h2 id="files-heading">Files</h2>
      <Picker class="ref-picker" label="Branch or tag" value={page.ref} groups={refGroups} onChange={pickRef} />
    </div>
    <div class="row">
      {#if owner}<a class="label" href="#/a/{enc(page.repo)}">Access</a>{/if}
      <a class="label" href="#/p/{enc(page.repo)}">Pull requests</a>
      <CloneBlock did={page.repo} />
    </div>
  </div>
  <div class="repo-path"><Crumbs repo={page.repo} gitRef={page.ref} path={page.path} /></div>
  {#if page.dir}
    <div class="table-scroll"><TreeTable repo={page.repo} gitRef={page.ref} path={page.path} entries={page.entries} /></div>
  {:else if page.file}
    <div class="file-body"><FileBody file={page.file} repo={page.repo} ref={page.ref} path={page.path} permalinkRef={page.commits[0]?.hash ?? page.ref} /></div>
  {/if}
</section>
{#if page.readme}
  <section class="repo-section" aria-labelledby="readme-heading">
    <div class="section-bar"><h2 id="readme-heading">{page.readme.path.split("/").pop()}</h2></div>
    <div class="readme"><Markdown source={page.readme.text} base={{ repo: page.repo, ref: page.ref, dir: page.readme.path.split("/").slice(0, -1).join("/") }} /></div>
  </section>
{/if}
<section class="repo-section" aria-labelledby="commits-heading">
  <div class="section-bar"><h2 id="commits-heading">Recent commits</h2></div>
  <CommitList repo={page.repo} commits={page.commits} />
</section>
