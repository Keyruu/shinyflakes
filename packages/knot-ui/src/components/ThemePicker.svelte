<script lang="ts">
  import Picker from "./Picker.svelte";

  const storageKey = "knot-color-mode";
  let mode = $state(document.documentElement.dataset.colorMode || "system");

  function choose(next: string) {
    mode = next;
    if (next === "light" || next === "dark") document.documentElement.dataset.colorMode = next;
    else delete document.documentElement.dataset.colorMode;
    try {
      if (next === "system") localStorage.removeItem(storageKey);
      else localStorage.setItem(storageKey, next);
    } catch {
      // The switch still works for this page if storage is unavailable.
    }
  }
</script>

<div class="theme-picker">
  <span class="label">Theme</span>
  <Picker
    label="Theme"
    value={mode}
    onChange={choose}
    groups={[{ items: [{ value: "system", label: "System" }, { value: "light", label: "Light" }, { value: "dark", label: "Dark" }] }]}
  />
</div>
