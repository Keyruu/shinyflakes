<script lang="ts">
  let { text, label, idle = "Copy" }: { text: string; label: string; idle?: string } = $props();
  let status = $state<string | null>(null);

  // the clipboard api needs a secure context, which the plain-http LAN origin is not
  async function copy() {
    try {
      if (window.isSecureContext && navigator.clipboard) await navigator.clipboard.writeText(text);
      else {
        const area = Object.assign(document.createElement("textarea"), { value: text });
        document.body.append(area);
        area.select();
        const ok = document.execCommand("copy");
        area.remove();
        if (!ok) throw new Error("copy blocked");
      }
      status = "Copied";
    } catch {
      status = "Copy failed";
    }
    setTimeout(() => (status = null), 1200);
  }
</script>

<button class="copy" type="button" aria-label="Copy {label}" onclick={copy}>{status ?? idle}</button>
