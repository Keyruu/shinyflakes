import { describe, expect, it } from "vitest";
import { ago, exact } from "./dates.ts";

describe("dates", () => {
  it("formats relative and absolute times", () => {
    const now = Date.parse("2026-01-10T12:00:00Z");
    expect(ago("2026-01-10T11:58:00Z", now)).toMatch(/2 minutes ago/);
    expect(ago("2026-01-07T12:00:00Z", now)).toMatch(/3 days ago/);
    expect(ago(undefined, now)).toBe("");
    expect(exact("not a date")).toBe("");
    expect(exact("2026-01-10T11:58:00Z")).not.toBe("");
  });
});
