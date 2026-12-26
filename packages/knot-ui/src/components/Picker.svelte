<script lang="ts">
  import { Select } from "bits-ui";

  // A styled bits-ui Select standing in for the old native <select>s.
  interface Group {
    heading?: string;
    items: { value: string; label: string }[];
  }

  let {
    label,
    value,
    groups,
    onChange,
    class: className = "",
  }: {
    label: string;
    value: string;
    groups: Group[];
    onChange: (value: string) => void;
    class?: string;
  } = $props();

  const items = $derived(groups.flatMap((group) => group.items));
  const selected = $derived(items.find((item) => item.value === value)?.label ?? value);
</script>

<Select.Root type="single" {value} {items} onValueChange={(next) => next && next !== value && onChange(next)}>
  <Select.Trigger class="picker-trigger {className}" aria-label={label}>
    <span class="picker-value">{selected}</span><span class="picker-caret" aria-hidden="true">▾</span>
  </Select.Trigger>
  <Select.Portal>
    <Select.Content class="picker-content" sideOffset={4} align="start">
      <Select.Viewport>
        {#each groups as group, index (index)}
          <Select.Group>
            {#if group.heading}<Select.GroupHeading class="picker-heading label">{group.heading}</Select.GroupHeading>{/if}
            {#each group.items as item (item.value)}
              <Select.Item class="picker-item" value={item.value} label={item.label}>
                {#snippet children({ selected })}
                  <span class="picker-check" aria-hidden="true">{selected ? "✓" : ""}</span>{item.label}
                {/snippet}
              </Select.Item>
            {/each}
          </Select.Group>
        {/each}
      </Select.Viewport>
    </Select.Content>
  </Select.Portal>
</Select.Root>
