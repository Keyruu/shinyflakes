export const enc = (value: string): string => encodeURIComponent(value);

export const dec = (value: string): string => {
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
};

export const bytes = (n: number): string => {
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${(n / 1024 / 1024).toFixed(1)} MB`;
};

export const short = (oid: unknown): string => String(oid || "").slice(0, 8);

export const textOf = (value: unknown): string =>
  typeof value === "string"
    ? value
    : value && typeof value === "object" && "text" in value
      ? String((value as { text: unknown }).text || "")
      : "";

/** `#/r/<did>/<ref>/<path…>` with each path segment encoded. */
export const pathSuffix = (path: string): string =>
  path ? "/" + path.split("/").map(enc).join("/") : "";

export const firstLine = (value: string | undefined): string => (value || "").split("\n")[0];
