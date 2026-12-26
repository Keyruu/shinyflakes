<script lang="ts">
  import { Popover } from "bits-ui";
  import { CLONE_URLS } from "../lib/config.ts";
  import CopyButton from "./CopyButton.svelte";

  let { did }: { did: string } = $props();
</script>

<!-- a toolbar dropdown: the URLs overlay the page instead of pushing the files down -->
<Popover.Root>
  <Popover.Trigger class="clone-toggle label">Clone <span aria-hidden="true">▾</span></Popover.Trigger>
  <Popover.Portal>
    <Popover.Content class="popover clone-popover" sideOffset={6} align="end">
      <div class="clone-urls">
        {#each CLONE_URLS(did) as [label, url] (label)}
          <div class="clone-url">
            <span class="label">{label}</span>
            <div class="row">
              <code>{url}</code>
              <CopyButton text={url} label="{label} clone URL" />
            </div>
          </div>
        {/each}
      </div>
    </Popover.Content>
  </Popover.Portal>
</Popover.Root>
