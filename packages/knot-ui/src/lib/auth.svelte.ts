// atproto OAuth as a public browser client (@atcute/oauth-browser-client, the
// library Tangled web uses). Sessions are DPoP-bound and persisted by the
// library in localStorage. The signed-in agent only ever talks to the
// viewer's own PDS, to mint short-lived service-auth JWTs for the knot.

import {
  CompositeDidDocumentResolver,
  CompositeHandleResolver,
  DohJsonHandleResolver,
  LocalActorResolver,
  PlcDidDocumentResolver,
  WebDidDocumentResolver,
  WellKnownHandleResolver,
  XrpcHandleResolver,
  type HandleResolver,
} from "@atcute/identity-resolver";
import type { ActorIdentifier, Did } from "@atcute/lexicons";
import {
  OAuthUserAgent,
  configureOAuth,
  createAuthorizationUrl,
  deleteStoredSession,
  finalizeAuthorization,
  getSession,
  listStoredSessions,
  signOut as revokeSession,
} from "@atcute/oauth-browser-client";
import { KNOT_ORIGIN, PROFILE_PDS } from "./config.ts";
import { clientMetadata } from "./oauthMetadata.ts";
import { MissingGrant, scopeCovers } from "./scopes.ts";
import { setViewer, type Viewer } from "./xrpc.ts";

// Browsers can't query DNS, so TXT records go through DNS-over-HTTPS; the
// owner's PDS answers for handles that only publish /.well-known.
class FallbackHandleResolver implements HandleResolver {
  constructor(private readonly resolvers: HandleResolver[]) {}
  async resolve(...args: Parameters<HandleResolver["resolve"]>) {
    let failure: unknown;
    for (const resolver of this.resolvers) {
      try {
        return await resolver.resolve(...args);
      } catch (cause) {
        failure = cause;
      }
    }
    throw failure;
  }
}

export const identityResolver = new LocalActorResolver({
  handleResolver: new FallbackHandleResolver([
    new CompositeHandleResolver({
      strategy: "dns-first",
      methods: {
        dns: new DohJsonHandleResolver({ dohUrl: "https://cloudflare-dns.com/dns-query" }),
        http: new WellKnownHandleResolver(),
      },
    }),
    new XrpcHandleResolver({ serviceUrl: PROFILE_PDS }),
  ]),
  didDocumentResolver: new CompositeDidDocumentResolver({
    methods: { plc: new PlcDidDocumentResolver(), web: new WebDidDocumentResolver() },
  }),
});

export type AuthState =
  | { kind: "unavailable" }
  | { kind: "anonymous"; error?: string }
  | { kind: "busy" }
  | { kind: "signed-in"; did: string; handle?: string };

export const auth: { state: AuthState } = $state({ state: { kind: "anonymous" } });

let agent: OAuthUserAgent | null = null;
let configured = false;

// Production uses the published client metadata. Anywhere else (vite dev on
// 127.0.0.1) the atproto loopback client stands in: its client_id is a
// `http://localhost` URL that carries redirect_uri and scope itself.
const clientConfig = (): { client_id: string; redirect_uri: string } | null => {
  if (!window.isSecureContext || !globalThis.crypto?.subtle) return null;
  if (location.origin === KNOT_ORIGIN) {
    return { client_id: clientMetadata.client_id, redirect_uri: clientMetadata.redirect_uris[0] };
  }
  if (import.meta.env.DEV && location.hostname === "127.0.0.1") {
    const redirect_uri = `${location.origin}/`;
    const search = new URLSearchParams({ redirect_uri, scope: clientMetadata.scope });
    return { client_id: `http://localhost?${search}`, redirect_uri };
  }
  return null;
};

const configure = (): boolean => {
  if (configured) return true;
  const metadata = clientConfig();
  if (!metadata) return false;
  configureOAuth({ metadata, identityResolver });
  configured = true;
  return true;
};

const mintWith =
  (current: OAuthUserAgent) =>
  async (aud: string, lxm: string): Promise<string> => {
    if (!scopeCovers(current.session.token.scope, lxm)) throw new MissingGrant(lxm);
    const exp = Math.floor(Date.now() / 1000) + 60;
    const params = new URLSearchParams({ aud, lxm, exp: String(exp) });
    const res = await current.handle(`/xrpc/com.atproto.server.getServiceAuth?${params}`);
    const body = (await res.json().catch(() => ({}))) as { token?: string; message?: string; error?: string };
    if (!res.ok || !body.token) {
      throw new Error(`Your PDS refused a token for ${lxm}: ${body.message || body.error || res.status}`);
    }
    return body.token;
  };

const adopt = (session: ConstructorParameters<typeof OAuthUserAgent>[0]) => {
  agent = new OAuthUserAgent(session);
  const did = agent.sub;
  const viewer: Viewer = { did, mint: mintWith(agent) };
  setViewer(viewer);
  auth.state = { kind: "signed-in", did };
  identityResolver
    .resolve(did as ActorIdentifier)
    .then(({ handle }) => {
      if (auth.state.kind === "signed-in" && auth.state.did === did && handle !== "handle.invalid") {
        auth.state = { kind: "signed-in", did, handle };
      }
    })
    .catch(() => {});
};

/** OAuth answers in the fragment, which the hash router would otherwise read as a route. */
export const isCallback = (hash: string): boolean => {
  if (hash.startsWith("#/")) return false;
  const params = new URLSearchParams(hash.slice(1));
  return params.has("state") && (params.has("code") || params.has("error")) && params.has("iss");
};

const safeReturn = (value: unknown): string =>
  typeof value === "string" && value.startsWith("#/") ? value : "#/";

const message = (cause: unknown): string => (cause instanceof Error ? cause.message : String(cause));

/** Finishes a pending callback or restores a stored session. Call once before routing. */
export async function initAuth(): Promise<void> {
  if (!configure()) {
    auth.state = { kind: "unavailable" };
    return;
  }
  if (isCallback(location.hash)) {
    const params = new URLSearchParams(location.hash.slice(1));
    history.replaceState(null, "", location.pathname + location.search);
    auth.state = { kind: "busy" };
    try {
      const { session, state } = await finalizeAuthorization(params);
      adopt(session);
      const returnTo = safeReturn((state as { returnTo?: unknown } | null)?.returnTo);
      history.replaceState(null, "", location.pathname + location.search + returnTo);
    } catch (cause) {
      auth.state = { kind: "anonymous", error: `Sign-in failed: ${message(cause)}` };
      history.replaceState(null, "", location.pathname + location.search + "#/");
    }
    return;
  }
  const [did] = listStoredSessions();
  if (!did) return;
  try {
    adopt(await getSession(did));
  } catch {
    // refresh token expired or revoked: start over anonymously
    deleteStoredSession(did);
    auth.state = { kind: "anonymous" };
  }
}

export async function signIn(identifier: string): Promise<void> {
  const trimmed = identifier.trim().replace(/^@/, "");
  if (!trimmed || !configure()) return;
  auth.state = { kind: "busy" };
  try {
    const url = await createAuthorizationUrl({
      target: { type: "account", identifier: trimmed as ActorIdentifier },
      scope: clientMetadata.scope,
      state: { returnTo: location.hash || "#/" },
    });
    // let the library finish persisting its PKCE/DPoP state
    await new Promise((resolve) => setTimeout(resolve, 200));
    location.assign(url);
  } catch (cause) {
    auth.state = { kind: "anonymous", error: `Couldn't start sign-in: ${message(cause)}` };
  }
}

export async function signOut(): Promise<void> {
  const did = agent?.sub;
  agent = null;
  setViewer(null);
  auth.state = { kind: "anonymous" };
  if (!did) return;
  try {
    await revokeSession(did as Did);
  } catch {
    deleteStoredSession(did as Did);
  }
}
