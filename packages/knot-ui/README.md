# knot-ui

The homepage of `knot.keyruu.de`: a Svelte 5 + TypeScript app that browses
the knot's repositories over same-origin XRPC. Anyone can browse public
repos; after atproto OAuth sign-in it also lists the repos you can read
privately and lets a repo's owner manage collaborators.

The knot serves exactly one file at `/` (`homepage.path` in
`modules/aspects/services/tangled/knot.nix`), so Vite and
`vite-plugin-singlefile` inline everything into one `dist/index.html`.

## Dev loop

```sh
npm install
npm run dev     # http://127.0.0.1:5173, /xrpc proxied to https://knot.keyruu.de
npm run check   # svelte-check
npm test        # vitest (jsdom)
npm run build   # dist/index.html + dist/oauth-client-metadata.json
```

Nix runs the same check, tests and build:
`nix build '.?submodules=1#knot-ui'`. Update `npmDepsHash` in
`package.nix` whenever `package-lock.json` changes.

## OAuth

- `src/lib/oauthMetadata.ts` holds the client metadata. The build writes it
  to `oauth-client-metadata.json`, Nix installs it next to `index.html`, and
  shard's Caddy serves it at the `client_id` URL,
  `https://knot.keyruu.de/oauth-client-metadata.json`
  (`modules/aspects/server/proxy-knot.nix`). Every other path still goes to
  the knot.
- It is a public browser client (`@atcute/oauth-browser-client`, as Tangled
  web uses) with DPoP-bound tokens that the library keeps in localStorage. The
  redirect URI is the homepage itself, and the callback arrives in the URL
  fragment. Before the hash router starts, `initAuth` finishes the callback
  and restores the route that was open at sign-in.
- Scopes are `atproto` plus `rpc:<method>?aud=*` for each knot method the UI
  calls (`src/lib/scopes.ts`; a test checks that the metadata covers them).
  The session never writes to your PDS. It only asks the PDS for short-lived
  service-auth JWTs, then sends them to the knot: `aud` is the repo DID for
  reads and writes, or `did:web:knot.keyruu.de` for `listSpaces`.
- `npm run dev` on `127.0.0.1` uses the atproto loopback client
  (`client_id=http://localhost?redirect_uri=…&scope=…`), so you can sign in
  locally without publishing metadata. Other origins, such as the plain HTTP
  LAN address, hide sign-in.

## Routes

The knot serves only `/`, so everything lives in the hash
(`src/lib/route.ts`):

| Route                          | Shows                                        |
| ------------------------------ | -------------------------------------------- |
| `#/r/<did>/<ref>/<path>`       | a folder or file                             |
| `…/<file>?L10` or `?L10-L20`   | a file with those lines selected             |
| `…/<file.md>?h=<heading>`      | rendered markdown, scrolled to that heading  |
| `#/c/<did>/<rev>`              | a commit and its diff                        |
| `#/p/<did>[/<rkey>]`           | pull requests                                |
| `#/a/<did>`                    | collaborators                                |

Markdown `#section` links become `?h=`, because the URL fragment belongs to
the router.
