<script lang="ts">
  import { ago, exact } from "../lib/dates.ts";

  let { value }: { value: unknown } = $props();
</script>

{#if value}<time datetime={String(value)} title={exact(value)}>{ago(value)}</time>{/if}
