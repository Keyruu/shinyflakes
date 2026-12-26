<script lang="ts">
  import { auth } from "../lib/auth.svelte.ts";
  import { loadMore, repos, spaces, type RepoSummary } from "../lib/repos.svelte.ts";
  import RepoLink from "./RepoLink.svelte";
  import ScreenArt from "./ScreenArt.svelte";

  let { pins }: { pins: string[] } = $props();

  const pinThemes = ["dots", "scanlines", "grid", "diagonal"];
  const byName = (a: RepoSummary, b: RepoSummary) => (a.name || a.did).localeCompare(b.name || b.did);
  const matches = (repo: RepoSummary, query: string) =>
    `${repo.name || repo.did} ${repo.description || ""} ${repo.did}`.toLowerCase().includes(query);

  // Profile pins can point at other knots; only use DIDs from our public list.
  const featured = $derived(
    pins.map((did) => repos.items.find((repo) => repo.did === did)).filter((repo): repo is RepoSummary => !!repo),
  );
  const query = $derived(repos.query.trim().toLowerCase());
  const pinned = $derived(
    featured
      .map((repo, i) => ({
        repo,
        pin: {
          emojis: repo.description?.match(/\p{RGI_Emoji}/gv)?.slice(0, 2) ?? ["📦"],
          theme: pinThemes[i % pinThemes.length],
        },
      }))
      .filter(({ repo }) => matches(repo, query)),
  );
  const rest = $derived(
    repos.items.filter((repo) => !featured.includes(repo) && matches(repo, query)).sort(byName),
  );
  const signedIn = $derived(auth.state.kind === "signed-in");
  const privateRepos = $derived(
    signedIn ? spaces.items.filter((repo) => matches(repo, query)).sort(byName) : [],
  );
  const total = $derived(repos.items.length + (signedIn ? spaces.items.length : 0));
  const visible = $derived(pinned.length + rest.length + privateRepos.length);
  const count = $derived(
    query
      ? `${visible} of ${total} loaded`
      : `${total} ${total === 1 ? "repo" : "repos"}${repos.cursor ? " loaded" : ""}`,
  );

  let loadingMore = $state(false);
  let moreError = $state("");

  async function more() {
    loadingMore = true;
    moreError = "";
    try {
      await loadMore();
    } catch (error) {
      moreError = error instanceof Error ? error.message : String(error);
    } finally {
      loadingMore = false;
    }
  }
</script>

<div class="screen">
  <h1 id="page-title">Repos</h1>
  <ScreenArt />
</div>
<div class="toolbar">
  <p class="label muted" role="status">{count}</p>
  <label class="search">
    <svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" aria-hidden="true">
      <circle cx="6.75" cy="6.75" r="4.25" /><path d="m9.75 9.75 3.75 3.75" />
    </svg>
    <input type="search" aria-label="Search repositories" placeholder="Search…" bind:value={repos.query} />
  </label>
</div>
{#if pinned.length}
  <ul class="pins" aria-label="Pinned repositories">
    {#each pinned as { repo, pin } (repo.did)}<RepoLink {repo} {pin} />{/each}
  </ul>
{/if}
{#if signedIn && spaces.error}
  <p class="panel err" role="alert">{spaces.error}</p>
{/if}
{#if privateRepos.length}
  <section class="listing">
    <h2>Your private repos</h2>
    <ul class="catalogue">
      {#each privateRepos as repo (repo.did)}<RepoLink {repo} />{/each}
    </ul>
  </section>
{/if}
{#if rest.length}
  <section class="listing">
    <h2>{featured.length || privateRepos.length ? "More repos" : "Repositories"}</h2>
    <ul class="catalogue">
      {#each rest as repo (repo.did)}<RepoLink {repo} />{/each}
    </ul>
  </section>
{/if}
{#if visible === 0}
  <p class="panel">{query ? "No loaded repos match your search." : "No repositories on this Knot yet."}</p>
{/if}
{#if repos.cursor}
  <p class="more">
    <button type="button" disabled={loadingMore} onclick={more}>Load more</button>
    <span class="err" role="status">{moreError}</span>
  </p>
{/if}
