import { KNOT_ORIGIN } from "./config.ts";
import { requestedScope } from "./scopes.ts";

// The single source of the OAuth client metadata. The build writes it to
// dist/oauth-client-metadata.json (vite.config.ts), Nix installs it next to
// index.html, and shard's Caddy serves it at `client_id`.
export const clientMetadata = {
  client_id: `${KNOT_ORIGIN}/oauth-client-metadata.json`,
  client_name: "knot.keyruu.de",
  client_uri: KNOT_ORIGIN,
  // The homepage is the only page the knot serves, so it takes the callback;
  // the response comes back in the URL fragment.
  redirect_uris: [`${KNOT_ORIGIN}/`],
  scope: requestedScope(),
  grant_types: ["authorization_code", "refresh_token"],
  response_types: ["code"],
  token_endpoint_auth_method: "none",
  application_type: "web",
  dpop_bound_access_tokens: true,
} as const;
