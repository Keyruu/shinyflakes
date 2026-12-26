<script lang="ts">
  import CopyButton from "./CopyButton.svelte";
  import Markdown from "./Markdown.svelte";
  import { bytes, enc, pathSuffix } from "../lib/format.ts";
  import { highlight } from "../lib/highlight.ts";
  import { lineSuffix, splitLines, type LineRange } from "../lib/route.ts";
  import type { FileView } from "../lib/views.ts";

  let {
    file,
    repo,
    ref,
    path,
    permalinkRef,
  }: {
    file: FileView;
    repo: string;
    ref: string;
    path: string;
    /** an immutable ref (the last commit touching this file) for permalinks */
    permalinkRef: string;
  } = $props();

  let html = $state<string | null>(null);
  let code = $state<HTMLElement | null>(null);
  // the selection lives in the URL; clicks rewrite it without a reload
  let selection = $state<LineRange | null>(splitLines(location.hash).lines ?? null);
  // where a shift-click extends from
  let anchor = $state<number | null>(splitLines(location.hash).lines?.start ?? null);

  // markdown renders and images show by default; a line selection needs the source
  const markdown = $derived(file.language === "markdown" && file.text !== null);
  const hasPreview = $derived(markdown || file.image !== null);
  const hasSource = $derived(file.text !== null);
  let chosen = $state<"preview" | "source" | null>(null);
  const mode = $derived(chosen ?? (hasPreview && !selection ? "preview" : "source"));
  $effect(() => {
    void file;
    chosen = null;
  });
  const dir = $derived(path.split("/").slice(0, -1).join("/"));

  const permalink = $derived(
    `${location.origin}${location.pathname}#/r/${enc(repo)}/${enc(permalinkRef)}${pathSuffix(path)}${lineSuffix(selection)}`,
  );

  $effect(() => {
    const { text, language } = file;
    html = null;
    if (text === null) return;
    let current = true;
    highlight(text, language)
      .then((out) => current && (html = out))
      .catch(() => {});
    return () => {
      current = false;
    };
  });

  // object URLs for private blobs live only as long as the page shows them
  $effect(() => {
    const { url, image } = file;
    return () => {
      if (url.startsWith("blob:")) URL.revokeObjectURL(url);
      if (image) URL.revokeObjectURL(image);
    };
  });

  // one delegated listener for every line number; the numbers are focusable
  // links, so Enter on them fires this too
  $effect(() => {
    if (!code) return;
    const el = code;
    el.addEventListener("click", onclick);
    return () => el.removeEventListener("click", onclick);
  });

  // give every number a real link, so middle-click and "copy link" work too
  $effect(() => {
    if (!code || !html) return;
    const { base } = splitLines(location.hash);
    for (const ln of code.querySelectorAll<HTMLAnchorElement>("a.ln")) {
      const n = Number(ln.dataset.line);
      ln.href = base + lineSuffix({ start: n, end: n });
    }
  });

  // mark the selected lines; scroll to them once, when the file first renders
  let scrolled = false;
  $effect(() => {
    if (!code || !html) return;
    const range = selection;
    let first: HTMLElement | null = null;
    for (const line of code.querySelectorAll<HTMLElement>(".line[data-line]")) {
      const n = Number(line.dataset.line);
      const on = !!range && n >= range.start && n <= range.end;
      line.classList.toggle("selected", on);
      if (on && !first) first = line;
    }
    if (first && !scrolled) first.scrollIntoView({ block: "center" });
    scrolled = true;
  });

  function select(range: LineRange | null) {
    selection = range;
    const { base } = splitLines(location.hash);
    history.replaceState(history.state, "", base + lineSuffix(range));
  }

  function onclick(event: MouseEvent) {
    const ln = (event.target as Element).closest?.("a.ln") as HTMLAnchorElement | null;
    if (!ln) return;
    // let the browser handle new-tab and new-window clicks on the real link
    if (event.button !== 0 || event.metaKey || event.ctrlKey || event.altKey) return;
    event.preventDefault();
    const n = Number(ln.dataset.line);
    if (event.shiftKey && anchor !== null) {
      select({ start: Math.min(anchor, n), end: Math.max(anchor, n) });
      // a shift-click would otherwise also select the text in between
      window.getSelection()?.removeAllRanges();
    } else {
      anchor = n;
      select(selection && selection.start === n && selection.end === n ? null : { start: n, end: n });
    }
  }

  const rangeLabel = (r: LineRange) => (r.start === r.end ? `line ${r.start}` : `lines ${r.start}–${r.end}`);
</script>

<div class="file-actions">
  {#if hasPreview && hasSource}
    <div class="segmented" role="group" aria-label="View">
      <button class="action-button label" type="button" aria-pressed={mode === "preview"} onclick={() => (chosen = "preview")}>Preview</button>
      <button class="action-button label" type="button" aria-pressed={mode === "source"} onclick={() => (chosen = "source")}>Source</button>
    </div>
  {/if}
  {#if selection && mode === "source"}
    <span class="muted selection-label">{rangeLabel(selection)}</span>
    <CopyButton text={permalink} label="permalink to {rangeLabel(selection)}" idle="Copy permalink" />
    <button class="action-button label" type="button" onclick={() => select(null)}>Clear</button>
  {:else}
    <CopyButton text={permalink} label="permalink to this file" idle="Copy permalink" />
  {/if}
  <a class="action-button label" href={file.url} download={file.filename}>Download <span aria-hidden="true">↓</span></a>
  <a class="action-button label" href={file.url} target="_blank" rel="noreferrer">Raw <span aria-hidden="true">↗</span></a>
</div>
{#if mode === "preview" && file.image}
  <div class="image-preview"><img src={file.image} alt={file.filename} /></div>
{:else if mode === "preview" && markdown}
  <div class="file-markdown"><Markdown source={file.text!} base={{ repo, ref, dir }} /></div>
{:else if file.tooLarge}
  <p class="muted file-note">{bytes(file.size)} — too large to display inline</p>
{:else if file.text === null}
  <p class="muted file-note">binary file, {bytes(file.size)}</p>
{:else if html}
  <!-- Shiki escapes the source; colours come from the --shiki-* variables in app.css -->
  <div
    class="code-block numbered"
    data-language={file.language ?? "text"}
    style:--ln-digits={String(file.text.split("\n").length).length}
    bind:this={code}
  >
    {@html html}
  </div>
{:else}
  <pre class="code-block" data-language="text"><code>{file.text}</code></pre>
{/if}
