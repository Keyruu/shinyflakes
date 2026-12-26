<script lang="ts">
  import { Popover } from "bits-ui";
  import { auth, signIn, signOut } from "../lib/auth.svelte.ts";

  let open = $state(false);
  let identifier = $state("");

  function submit(event: SubmitEvent) {
    event.preventDefault();
    void signIn(identifier);
  }
</script>

{#if auth.state.kind === "signed-in"}
  <span class="viewer label" title={auth.state.did}>@{auth.state.handle ?? auth.state.did}</span>
  <button type="button" class="label" onclick={signOut}>Sign out</button>
{:else if auth.state.kind === "busy"}
  <span class="label muted" role="status">Signing in…</span>
{:else if auth.state.kind === "anonymous"}
  <Popover.Root bind:open>
    <Popover.Trigger class="profile-link label">Sign in</Popover.Trigger>
    <Popover.Portal>
      <Popover.Content class="popover" sideOffset={6} align="end">
        <form class="sign-in" onsubmit={submit}>
          <label class="label" for="sign-in-handle">Atproto handle</label>
          <div class="row">
            <input
              id="sign-in-handle"
              class="field"
              autocomplete="username"
              placeholder="alice.example.com"
              bind:value={identifier}
              required
            />
            <button type="submit">Continue</button>
          </div>
          <p class="muted hint">Signs in through your PDS to browse private repos you can read.</p>
        </form>
      </Popover.Content>
    </Popover.Portal>
  </Popover.Root>
{/if}
