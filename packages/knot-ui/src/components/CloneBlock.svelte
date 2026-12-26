<script lang="ts">
  import { Collapsible } from "bits-ui";
  import { CLONE_URLS } from "../lib/config.ts";
  import CopyButton from "./CopyButton.svelte";

  let { did }: { did: string } = $props();
</script>

<Collapsible.Root class="clone">
  <Collapsible.Trigger class="clone-toggle label">Clone</Collapsible.Trigger>
  <Collapsible.Content class="clone-urls">
    {#each CLONE_URLS(did) as [label, url] (label)}
      <div class="row">
        <span class="label">{label}</span><code>{url}</code>
        <CopyButton text={url} label="{label} clone URL" />
      </div>
    {/each}
  </Collapsible.Content>
</Collapsible.Root>
