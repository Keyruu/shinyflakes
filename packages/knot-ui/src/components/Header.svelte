<script lang="ts">
  import { KNOT_HOST, PROFILE_URL } from "../lib/config.ts";
  import AuthControls from "./AuthControls.svelte";
  import ThemePicker from "./ThemePicker.svelte";
</script>

<header class="shell">
  <a class="brand" href="#/"><span class="brand-mark" aria-hidden="true">▦</span>tangled / keyruu</a>
  <div class="header-tools">
    <AuthControls />
    <a class="profile-link label" href={PROFILE_URL} target="_blank" rel="noopener noreferrer">Tangled ↗</a>
    <span class="hostname label muted">{KNOT_HOST}</span>
    <ThemePicker />
  </div>
</header>
