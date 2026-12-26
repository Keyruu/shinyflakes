<script lang="ts">
  import { onMount } from "svelte";
  import AccessPanel from "./components/AccessPanel.svelte";
  import CommitView from "./components/CommitView.svelte";
  import Header from "./components/Header.svelte";
  import PullList from "./components/PullList.svelte";
  import PullView from "./components/PullView.svelte";
  import RepoList from "./components/RepoList.svelte";
  import RepoView from "./components/RepoView.svelte";
  import { listCollaborators } from "./lib/access.ts";
  import { auth, initAuth } from "./lib/auth.svelte.ts";
  import { forgetSpaces, loadMore, loadProfilePins, loadSpaces, manifestOf, repos } from "./lib/repos.svelte.ts";
  import { parseRoute } from "./lib/route.ts";
  import { loadCommit, loadPull, loadPulls, loadRepo } from "./lib/views.ts";

  type View =
    | { kind: "loading" }
    | { kind: "error"; message: string }
    | { kind: "repos"; pins: string[] }
    | { kind: "repo"; page: Awaited<ReturnType<typeof loadRepo>> }
    | { kind: "commit"; page: Awaited<ReturnType<typeof loadCommit>> }
    | { kind: "pulls"; data: Awaited<ReturnType<typeof loadPulls>> }
    | { kind: "pull"; data: Awaited<ReturnType<typeof loadPull>> }
    | { kind: "access"; repo: string; manifest: Awaited<ReturnType<typeof manifestOf>>; collaborators: Awaited<ReturnType<typeof listCollaborators>> };

  let view = $state<View>({ kind: "loading" });
  let generation = 0;

  async function load(): Promise<View> {
    const route = parseRoute(location.hash);
    switch (route.kind) {
      case "repo":
        return { kind: "repo", page: await loadRepo(route.repo, route.ref, route.path) };
      case "commit":
        return { kind: "commit", page: await loadCommit(route.repo, route.rev) };
      case "pulls":
        return { kind: "pulls", data: await loadPulls(route.repo) };
      case "pull":
        return { kind: "pull", data: await loadPull(route.repo, route.rkey) };
      case "access": {
        const [manifest, collaborators] = await Promise.all([manifestOf(route.repo), listCollaborators(route.repo)]);
        return { kind: "access", repo: route.repo, manifest, collaborators };
      }
      case "repos": {
        const [pins] = await Promise.all([
          loadProfilePins(),
          repos.ready ? null : loadMore(),
          auth.state.kind === "signed-in" ? loadSpaces(auth.state.did) : null,
        ]);
        return { kind: "repos", pins };
      }
    }
  }

  async function route() {
    const mine = ++generation;
    view = { kind: "loading" };
    try {
      const next = await load();
      if (mine === generation) view = next;
    } catch (error) {
      if (mine === generation) view = { kind: "error", message: error instanceof Error ? error.message : String(error) };
    }
  }

  // signing in or out changes what the knot shows, so read the page again
  const viewerDid = () => (auth.state.kind === "signed-in" ? auth.state.did : null);
  let ready = $state(false);
  let lastViewer: string | null = null;
  $effect(() => {
    const viewer = viewerDid();
    if (!ready || auth.state.kind === "busy" || viewer === lastViewer) return;
    lastViewer = viewer;
    forgetSpaces();
    void route();
  });

  onMount(() => {
    window.addEventListener("hashchange", route);
    initAuth().finally(() => {
      lastViewer = viewerDid();
      ready = true;
      void route();
    });
    return () => window.removeEventListener("hashchange", route);
  });
</script>

<Header />
<main class="shell" id="app">
  {#if auth.state.kind === "anonymous" && auth.state.error}
    <p class="panel err auth-error" role="alert">{auth.state.error}</p>
  {/if}
  {#if view.kind === "loading"}
    <p class="muted" role="status">Loading…</p>
  {:else if view.kind === "error"}
    <div class="panel">
      <p class="err" role="alert">{view.message}</p>
      <button type="button" onclick={route}>Retry</button>
    </div>
  {:else if view.kind === "repos"}
    <RepoList pins={view.pins} />
  {:else if view.kind === "repo"}
    <RepoView page={view.page} />
  {:else}
    <div class="panel">
      <a href="#/" class="label">← Repos</a>
      {#if view.kind === "pulls"}
        <PullList {...view.data} />
      {:else if view.kind === "pull"}
        <PullView {...view.data} />
      {:else if view.kind === "commit"}
        <CommitView page={view.page} />
      {:else if view.kind === "access"}
        <AccessPanel repo={view.repo} manifest={view.manifest} initial={view.collaborators} />
      {/if}
    </div>
  {/if}
</main>
