<script lang="ts">
  import { renderMarkdown } from "../lib/markdown.ts";

  let { source }: { source: string } = $props();
</script>

<!-- sanitized by DOMPurify in renderMarkdown -->
<div class="markdown">{@html renderMarkdown(source)}</div>
