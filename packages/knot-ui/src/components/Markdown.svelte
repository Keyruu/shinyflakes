<script lang="ts">
  import { renderMarkdown, type MarkdownBase } from "../lib/markdown.ts";
  import { blobObjectUrl } from "../lib/views.ts";

  let { source, base }: { source: string; base?: MarkdownBase } = $props();

  const html = $derived(renderMarkdown(source, base));
  let root = $state<HTMLElement | null>(null);

  // repo images load through the knot (with the token for private repos) and
  // show from object URLs, since the knot serves blobs as octet-stream
  $effect(() => {
    void html;
    if (!root || !base) return;
    const { repo, ref } = base;
    const urls: string[] = [];
    let live = true;
    for (const img of root.querySelectorAll<HTMLImageElement>("img[data-repo-path]")) {
      blobObjectUrl(repo, ref, img.dataset.repoPath!)
        .then((url) => {
          if (!live) return URL.revokeObjectURL(url);
          urls.push(url);
          img.src = url;
        })
        .catch(() => img.classList.add("broken"));
    }
    return () => {
      live = false;
      urls.forEach((url) => URL.revokeObjectURL(url));
    };
  });
</script>

<!-- sanitized by DOMPurify in renderMarkdown -->
<div class="markdown" bind:this={root}>{@html html}</div>
