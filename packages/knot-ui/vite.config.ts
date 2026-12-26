import { svelte } from "@sveltejs/vite-plugin-svelte";
import { defineConfig } from "vitest/config";
import { viteSingleFile } from "vite-plugin-singlefile";
import { clientMetadata } from "./src/lib/oauthMetadata.ts";

// The knot serves exactly one file at `/`, so everything is inlined into
// dist/index.html. In dev, /xrpc goes to the live knot; OAuth then uses the
// atproto loopback client (see src/lib/auth.svelte.ts).
export default defineConfig(({ mode }) => ({
  plugins: [
    svelte(),
    viteSingleFile(),
    {
      name: "oauth-client-metadata",
      apply: "build",
      generateBundle() {
        this.emitFile({
          type: "asset",
          fileName: "oauth-client-metadata.json",
          source: JSON.stringify(clientMetadata, null, 2) + "\n",
        });
      },
    },
  ],
  server: {
    host: "127.0.0.1",
    port: 5173,
    strictPort: true,
    proxy: {
      "/xrpc": { target: "https://knot.keyruu.de", changeOrigin: true },
    },
  },
  build: { target: "es2024" },
  // Svelte must resolve its client build so tests can mount components
  resolve: mode === "test" ? { conditions: ["browser"] } : undefined,
  test: {
    environment: "jsdom",
    include: ["src/**/*.test.ts"],
    // builders can be slow and busy; the DOM tests mount the whole app
    testTimeout: 30_000,
  },
}));
