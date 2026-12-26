<script lang="ts">
  import { ANCHOR_PREFIX, renderMarkdown, type MarkdownBase } from "../lib/markdown.ts";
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

  // "#section" links scroll within the document; the URL hash is the router's
  $effect(() => {
    if (!root) return;
    const el = root;
    const onClick = (e: MouseEvent) => {
      if (e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      const a = (e.target as Element).closest<HTMLAnchorElement>("a[data-anchor]");
      if (!a) return;
      e.preventDefault();
      el.querySelector(`[id="${CSS.escape(ANCHOR_PREFIX + a.dataset.anchor)}"]`)?.scrollIntoView({ behavior: "smooth" });
    };
    el.addEventListener("click", onClick);
    return () => el.removeEventListener("click", onClick);
  });
</script>

<!-- sanitized by DOMPurify in renderMarkdown -->
<div class="markdown" bind:this={root}>{@html html}</div>
