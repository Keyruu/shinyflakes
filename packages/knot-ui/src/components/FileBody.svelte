<script lang="ts">
  import { bytes } from "../lib/format.ts";
  import { highlight } from "../lib/highlight.ts";
  import type { FileView } from "../lib/views.ts";

  let { file }: { file: FileView } = $props();

  let html = $state<string | null>(null);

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
    const url = file.url;
    return () => {
      if (url.startsWith("blob:")) URL.revokeObjectURL(url);
    };
  });
</script>

<div class="file-actions">
  <a class="action-button label" href={file.url} download={file.filename}>Download <span aria-hidden="true">↓</span></a>
  <a class="action-button label" href={file.url} target="_blank" rel="noreferrer">Raw <span aria-hidden="true">↗</span></a>
</div>
{#if file.tooLarge}
  <p class="muted file-note">{bytes(file.size)} — too large to display inline</p>
{:else if file.text === null}
  <p class="muted file-note">binary file, {bytes(file.size)}</p>
{:else if html}
  <!-- Shiki escapes the source; colours come from the --shiki-* variables in app.css -->
  <div class="code-block" data-language={file.language}>{@html html}</div>
{:else}
  <pre class="code-block" data-language="text"><code>{file.text}</code></pre>
{/if}
