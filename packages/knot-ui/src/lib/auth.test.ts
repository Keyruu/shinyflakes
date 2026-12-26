import { describe, expect, it } from "vitest";
import { isCallback } from "./auth.svelte.ts";

describe("isCallback", () => {
  it("tells an OAuth fragment from a route", () => {
    expect(isCallback("#state=abc&iss=https%3A%2F%2Fpds.test&code=xyz")).toBe(true);
    expect(isCallback("#state=abc&iss=https%3A%2F%2Fpds.test&error=access_denied")).toBe(true);
    expect(isCallback("#/r/did%3Aplc%3Aabc")).toBe(false);
    expect(isCallback("")).toBe(false);
  });
});
