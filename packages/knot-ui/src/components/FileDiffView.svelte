<script lang="ts">
  import { counts, isBinary, isSubmodule, pathOf, present, rowsOf, statusOf, type FileDiff } from "../lib/diff.ts";
  import { enc, pathSuffix } from "../lib/format.ts";
  import { highlightLines, languageFor } from "../lib/highlight.ts";
  import { lineSuffix } from "../lib/route.ts";
  import { readText } from "../lib/views.ts";

  let {
    repo,
    base,
    head,
    diff,
    open = false,
    id,
  }: { repo: string; base: string; head: string; diff: FileDiff; open?: boolean; id?: string } = $props();

  // past this many rows a diff only renders on request
  const LARGE = 2000;

  const status = $derived(statusOf(diff));
  const path = $derived(pathOf(diff));
  const change = $derived(counts(diff));
  const rows = $derived(rowsOf(diff));
  const lhsPath = $derived(diff.lhsSrc?.path ?? "");

  // svelte-ignore state_referenced_locally (only the initial value: the user toggles it afterwards)
  let expanded = $state(open);
  let large = $derived(rows.length > LARGE);
  let showLarge = $state(false);
  let body = $state<
    | { kind: "idle" }
    | { kind: "loading" }
    | { kind: "note"; text: string }
    | { kind: "error"; text: string }
    | { kind: "ready"; lhs: string[]; rhs: string[] }
  >({ kind: "idle" });

  async function load() {
    if (body.kind !== "idle") return;
    if (isSubmodule(diff)) return void (body = { kind: "note", text: "Submodule changed." });
    if (isBinary(diff)) return void (body = { kind: "note", text: "Binary file not shown." });
    if (!rows.length) return void (body = { kind: "note", text: "No line changes (mode or rename only)." });
    body = { kind: "loading" };
    try {
      const [lhsText, rhsText] = await Promise.all([
        present(diff.lhsSrc) ? readText(repo, base, diff.lhsSrc.path) : "",
        present(diff.rhsSrc) ? readText(repo, head, diff.rhsSrc.path) : "",
      ]);
      if (lhsText === null || rhsText === null) return void (body = { kind: "note", text: "File too large or not text." });
      const language = languageFor(path);
      const [lhs, rhs] = await Promise.all([highlightLines(lhsText, language), highlightLines(rhsText, language)]);
      body = { kind: "ready", lhs, rhs };
    } catch (error) {
      body = { kind: "error", text: error instanceof Error ? error.message : String(error) };
    }
  }

  $effect(() => {
    if (expanded && (!large || showLarge)) void load();
  });

  const lineLink = (ref: string, file: string, n: number) =>
    `#/r/${enc(repo)}/${enc(ref)}${pathSuffix(file)}${lineSuffix({ start: n, end: n })}`;
  const statusLabel = { added: "A", deleted: "D", modified: "M", renamed: "R" } as const;
</script>

<details class="file-diff" {id} bind:open={expanded}>
  <summary>
    <span class="diff-status {status}" title={status}>{statusLabel[status]}</span>
    <span class="diff-path mono">
      {#if status === "renamed"}<span class="muted">{diff.lhsSrc?.path} →</span> {/if}{path}
    </span>
    <span class="diff-counts mono">
      {#if change.added}<span class="added">+{change.added}</span>{/if}
      {#if change.removed}<span class="removed">−{change.removed}</span>{/if}
    </span>
    {#if status !== "deleted"}
      <a class="label diff-view" href="#/r/{enc(repo)}/{enc(head)}{pathSuffix(path)}" onclick={(e) => e.stopPropagation()}>View</a>
    {/if}
  </summary>

  {#if large && !showLarge}
    <p class="muted file-note">
      Large diff ({rows.length} lines).
      <button type="button" onclick={() => (showLarge = true)}>Show anyway</button>
    </p>
  {:else if body.kind === "loading" || body.kind === "idle"}
    <p class="muted file-note" role="status">Loading…</p>
  {:else if body.kind === "note"}
    <p class="muted file-note">{body.text}</p>
  {:else if body.kind === "error"}
    <p class="err file-note" role="alert">{body.text}</p>
  {:else}
    <div class="diff-scroll">
      <table class="diff">
        <tbody>
          {#each rows as row, i (i)}
            {#if row.kind === "hunk"}
              <tr class="hunk"><td colspan="3" class="mono">@@ −{row.lhs} +{row.rhs} @@</td></tr>
            {:else if row.kind === "context"}
              <tr>
                <td class="num"><a href={lineLink(base, lhsPath, row.lhs)}>{row.lhs}</a></td>
                <td class="num"><a href={lineLink(head, path, row.rhs)}>{row.rhs}</a></td>
                <td class="code"><span class="sign"> </span>{@html body.rhs[row.rhs - 1] ?? ""}</td>
              </tr>
            {:else if row.kind === "removed"}
              <tr class="removed">
                <td class="num"><a href={lineLink(base, lhsPath, row.lhs)}>{row.lhs}</a></td>
                <td class="num"></td>
                <td class="code"><span class="sign">−</span>{@html body.lhs[row.lhs - 1] ?? ""}</td>
              </tr>
            {:else}
              <tr class="added">
                <td class="num"></td>
                <td class="num"><a href={lineLink(head, path, row.rhs)}>{row.rhs}</a></td>
                <td class="code"><span class="sign">+</span>{@html body.rhs[row.rhs - 1] ?? ""}</td>
              </tr>
            {/if}
          {/each}
        </tbody>
      </table>
    </div>
  {/if}
</details>
