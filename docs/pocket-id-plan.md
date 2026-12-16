# Pocket ID trial, replacing Authelia and dash.peeraten.net: spec

**Decision:** Run Pocket ID on `shard` next to Authelia, apply runtime settings with OpenTofu using the [declarative-runtime](https://github.com/applicative-systems/declarative-runtime) pattern, move services over one at a time, then remove Authelia. Pocket ID's apps page replaces `dash.peeraten.net` if phase 0 shows it can.

Why: Authelia needs `authelia-merge-users`, `<name>PasswordHash` secrets and `authelia-user-hash` only to make passwords "seed once, then the user owns it". Pocket ID has no passwords. The first login is a one-time link, and after that users manage their own passkeys.

**Status: the [standalone pairing](https://github.com/Keyruu/declarative-runtime/blob/9658d6f0d2cca880253ebd5c6be155c7a4d71b79/services/pocket-id/README.md) and
[Shinyflakes aspect](../modules/aspects/server/pocket-id/) pass local VM
tests. The next deployment starts Pocket ID privately on `shard`.** Invitations
remain opt-in, Caddy stays off and applications still use Authelia.

## Starting the trial (requires separate deployment authorization)

1. Add independent `pocketIdEncryptionKey` and `pocketIdStaticApiKey` values
   to [SOPS](secrets.md). Keep the encryption key stable and recoverable.
   Check the existing `<clientId>ClientSecret` keys and `resendApiKey`; do not
   regenerate them. Keep at least one active admin in private `den.people`.
2. [Shard](../modules/hosts/shard/default.nix) already includes
   `den.aspects.server.pocket-id`, which enables the service. Build
   with `nixos-rebuild build --flake '.?submodules=1#shard'`. After an approved
   activation, verify `declarative-pocket-id.service` succeeded and
   `http://127.0.0.1:1411/healthz` returns 204 **before** exposing the site.
3. Apply the [proxied DNS record](../terraform/cloudflare/dns.nix) for
   `id.peeraten.net` separately. When ready, enable
   `services.my.pocket-id.proxy.enable = true;` on shard. This opts into
   Caddy's WAF, Cloudflare-only access and the Gatus check. Verify the setup
   page cannot create another admin and client IP headers are trustworthy.
4. As root on shard, run `pocket-id-login-code lucas 15m` in a private terminal.
   Open the link at the final hostname and enroll a passkey. Never paste the
   link into logs or tickets.
5. Pilot Karakeep. Keep Authelia and both client registrations until the
   existing account and its data are verified. Roll back by restoring the app's
   original provider settings, not by deleting Pocket ID state.

## What done looks like

- `nixos-rebuild switch` on `shard` creates or updates every Pocket ID user, group and OIDC client from `den.people` and the `oidc-config` quirk. Nobody touches the admin UI.
- During migration, set `den.people.<name>.pocketId.invite = true` only when that person needs access. After the pilot, decide when to make invitations the default for new non-admins.
- Every service that uses OIDC today logs in through Pocket ID, and existing accounts stay linked. No duplicate users in Matrix, Immich, Karakeep, Paperless, Jellyfin, Gotify, Seerr, Silo, Norish or Headscale.
- `dash.peeraten.net` redirects to Pocket ID's apps page, or the dashboard is gated by Pocket ID (see phase 5).
- `status.peeraten.net` is gated by Pocket ID.
- `authelia.nix`, both Authelia helper packages and the password secrets are deleted.

## Signing in

| Who | How |
| --- | --- |
| Has a phone with a screen lock | Passkey stored in the phone's built-in keychain (iCloud Keychain or Google Password Manager). It's there by default, so no password manager app is needed. |
| Laptop or desktop | Windows Hello or Touch ID, or **Use another device**: the laptop shows a QR code and the phone approves with its passkey. |
| Lost their phone, or has no passkey yet | An admin sends a one-time email link or uses `pocket-id-login-code <user>`. Both lead into adding a new passkey. |
| TV, Jellyfin app | No change: TV apps never used the SSO plugin, which is browser-only. Use Jellyfin **Quick Connect**: the TV shows a code and you approve it from a logged-in phone. |
| TV browser | **Use another device**: scan the QR code with a phone and approve. With no camera, type the shown code on the phone. |
| TV or CLI app that supports the device code grant | Set `deviceCodeEnabled` on that client (not needed for any current service). |

Keep self-service email login off until we can exclude admins. Bootstrap the first human admin with a one-time link delivered out of band, then register a passkey. The API key is separate from human sign-in.

## Server: `modules/aspects/server/pocket-id/` on shard

nixpkgs ships `pocket-id` 2.19.3 and `services.pocket-id` (`settings`, `credentials`, `dataDir = /var/lib/pocket-id`).

**Domain: `id.peeraten.net`. Pick it once and keep it.** Passkeys are bound to the domain, so changing it later invalidates every passkey. Authelia keeps `auth.peeraten.net` until it's removed.

| Setting | Value | Why |
| --- | --- | --- |
| `APP_URL` | `https://id.peeraten.net` | Must match the browser address for passkeys. |
| `HOST` / `PORT` | `127.0.0.1` / `1411` | Caddy proxies it, same pattern as Authelia on 8010. |
| `credentials.ENCRYPTION_KEY` | sops `pocketIdEncryptionKey` | Required. |
| `credentials.STATIC_API_KEY` | sops `pocketIdStaticApiKey` | Full admin access. Share only with the local OpenTofu unit. |
| `credentials.SMTP_PASSWORD` | sops `resendApiKey` (existing) | Reuse the Authelia notifier key. |
| `SMTP_*` | `HOST=smtp.resend.com`, `PORT=587`, `TLS=starttls`, `USER=resend`, `FROM=auth@lab.keyruu.de` | Copied from Authelia's notifier. |
| `UI_CONFIG_DISABLED` | `true` | All settings come from env. |
| `AUTO_CREATE_OIDC_CLIENT_SECRET` | `false` | The provisioner sets secrets from sops, so there's no throwaway secret to revoke. |
| `HOME_PAGE_URL` | `/settings/apps` | Apps page as the landing page (phase 5). |
| `ALLOW_USER_SIGNUPS` | `disabled` | Users only come from `den.people`. |
| `EMAIL_ONE_TIME_ACCESS_AS_ADMIN_ENABLED` | `true` | Allows admin-initiated invitations, not automatic sending. |
| `EMAIL_ONE_TIME_ACCESS_AS_UNAUTHENTICATED_ENABLED` | `false` | No separate admin exclusion in the [v2.19.3 settings](https://github.com/pocket-id/pocket-id/blob/v2.19.3/backend/internal/appconfig/model.go). |
| `TRUST_PROXY` / `TRUSTED_PLATFORM` | `127.0.0.1` / `CF-Connecting-IP` | The NixOS setting is boolean. Pass the exact loopback address via `credentials.TRUST_PROXY` instead of trusting all proxies. |
| `ANALYTICS_DISABLED` | `true` | |

Also in the module:

- Caddy vhost `id.peeraten.net` with `import coraza-waf` and `import cloudflare-only`, as `auth.peeraten.net` has. **Test passkey registration through the WAF**, because WebAuthn JSON bodies may trip CRS rules.
- The registry backs up `/var/lib/pocket-id` including `declarative-terraform/`. Treat the backup as sensitive and restore the database and state together.
- A Gatus check on `/healthz` through `services.my.pocket-id.monitor` expecting HTTP **204**.
- DNS is a separate Terraform change, not created by this module.

## Provisioning on shard: `declarative-pocket-id.service`

Den merges the sibling files in [the Pocket ID folder](../modules/aspects/server/pocket-id/)
into `den.aspects.server.pocket-id`. [default.nix](../modules/aspects/server/pocket-id/default.nix) imports
`inputs.declarative-runtime.nixosModules.pocket-id` from the
[Keyruu fork's `pocket-id` branch](https://github.com/Keyruu/declarative-runtime/tree/pocket-id/services/pocket-id).
The fork owns the schema, provider, systemd unit and portable VM test.
Shinyflakes owns Den mapping, SOPS, invitations and service integration.
The [Tack pin](../.tack/pins.toml) keeps the fork's nixpkgs for its aggregate
VM test so other providers match their vendored schemas. The fleet VM and
shard use Shinyflakes' nixpkgs (Pocket ID 2.19.3), with the same
`pocket-id/pocketid` 2.6.0 provider. Switch the pin back to upstream once the
pairing is available there.

### One SOPS key, two consumers

- **Admin access:** the stock NixOS module receives `credentials.STATIC_API_KEY`
  from the `pocketIdStaticApiKey` path. The runtime's `tokenFile` defaults to that
  same path. Pocket ID [creates an internal admin identity on first use](https://github.com/pocket-id/pocket-id/blob/v2.19.3/backend/internal/apikey/service.go#L223-L260).
  The reconciler authenticates once with `GET /api/user-groups` before OpenTofu
  starts. Otherwise concurrent first writes can race to create that identity
  and fail with HTTP 401 even with a valid key.
- **Client access:** [Karakeep on glass](../modules/aspects/services/karakeep.nix)
  still reads `OAUTH_CLIENT_SECRET` from its SOPS template. On shard, the adapter
  declares the same `karakeepClientSecret` and passes its local path as
  `runtime.client.karakeep.client_secretFile`. Authelia keeps its PBKDF2 digest.
  Den passes only metadata; no plaintext crosses hosts.
- **Apply:** the oneshot reads systemd credentials into sensitive `TF_VAR_*`
  variables. Generated JSON contains references, not secrets. Declared usernames
  and emails are still store-visible, as with Authelia.
- **Rotation:** SOPS `restartUnits` reruns both consumers on API-key changes,
  and just the reconciler on client-secret changes on shard. Coordinate app
  reloads separately: the provider can revoke the previous client secret
  immediately. Don't rotate during migration.

### Generate resources from Den

| Provider resource | Source |
| --- | --- |
| `pocketid_group` | Static groups and one `<service>_users` group per protected service, even with no members. Replace `-` with `_` as in Authelia. |
| `pocketid_user` | Key by username from `den.people`. Map `email`, `displayname` → `display_name`, admin membership → `is_admin`, and static groups plus `service-access` → group ID references. Set `first_name` and `last_name` explicitly to `""` when absent (see trial). |
| `pocketid_client` | From [`oidc-config`](../modules/aspects/options/my/services.nix): `clientId` → `client_id`, `title` → `name`, `redirectUris` → `callback_urls`, `requirePkce` → `pkce_enabled`, `https://${domain}` → `launch_url`. The quirk doesn't yet carry `dashboard.icon`; add it before mapping `logo_url`. |
| Client access | Set `allowed_user_groups` to the service group's ID reference, **never an empty list** (unrestricted). For `tokenEndpointAuthMethod == "none"`, set `is_public = true` and omit the secret. Otherwise use SOPS `<clientId>ClientSecret`, not `oidc.clientSecret` (Authelia digest). |

Keep `claimsPolicy` and `scopes` on the Authelia side. Verify the claims each app actually receives before switching.

### Apply and offboarding

- `declarative-pocket-id.service` runs after Pocket ID starts, on config changes
  and on credential changes. There is no timer. The provider uses loopback.
- The service account owns `<dataDir>/declarative-terraform` (0700).
  **Local state is unencrypted** (0600) and includes plaintext client secrets.
  A private saved plan under `/run` is checked and then applied or rejected.
  The guard blocks the whole plan on any deletion or replacement.
- Keep a departing person's record and set `pocketId.disabled = true` in the
  private registry. The adapter clears Pocket ID group membership and admin
  status without changing the user ID. Revoke other grants separately, including
  Authelia and mesh access. Missing declarations are not a safe offboarding method.
- Invitations run only after successful provisioning, for selected active
  non-admins. A successful [email request](https://github.com/pocket-id/pocket-id/blob/v2.19.3/backend/internal/onetimeaccess/handler.go)
  writes a marker by user ID. A rejected request fails the unit and retries on
  its next run. HTTP 204 means accepted, not delivered; delivery is asynchronous.
  The default link TTL is 15 minutes. Use the [login-code helper](../modules/aspects/server/pocket-id/login-code.nix)
  for a missed link. No login links go into OpenTofu state.

## Moving services

A service switches by changing its issuer to `https://id.peeraten.net`. Clients exist in both IdPs during the trial, with the same ID and secret, so reverting the issuer does not require rotating credentials. Some apps also need callback or account-linking changes. The `sub` claim changes with the IdP, so every app that keys accounts on `sub` must link on something else.

| Service | Host | Linking risk | What to do |
| --- | --- | --- | --- |
| karakeep (**pilot**) | glass | links by email when enabled | Keep Authelia’s `claimsPolicy` during the trial. Check the email claim and reuse of the existing account. |
| immich | glass | links by email when enabled | Check mobile app login (`app.immich:///` callback). Rename the button text. |
| paperless | glass | allauth does **not** link by default | Connect the new provider from a logged-in session (Profile → connected accounts) before turning off the old one. |
| matrix | shard | `subject_template: "{{ user.sub }}"` creates new users | New `idp_id: pocketid`, `allow_existing_users: true` to link by localpart, `user_profile_method: auto`. `preferred_username` must equal the `den.people` key. |
| jellyfin | glass | plugin maps by username | New `OidConfigs` key `pocketid`, so the redirect URI becomes `…/sso/OID/redirect/pocketid`. `RoleClaim=groups` keeps working. |
| gotify, seerr, silo, norish | shard, glass | check each | Test one login per app. |
| headscale | shard | currently configured for Authelia | Verify identity mapping and access before switching the issuer. Update `docs/tailnet-plan.md`. |

Every person has to log in once to register a passkey. Send the emails when a service switches, not before, so the one-time links don't expire unused.

## Dashboard and forward auth (phase 5)

`dash.peeraten.net` and `status.peeraten.net` use Authelia `forward_auth`. Pocket ID only speaks OIDC.

- **dash:** set `HOME_PAGE_URL=/settings/apps` and redirect `dash.peeraten.net` to `https://id.peeraten.net`. The dashboard lists cockpit, copyparty, glance, radicale and scrutiny, which have no OIDC. Each would get a **launcher-only client**: `launchURL` and logo, group-restricted, no callback. Phase 0 must confirm that such a client shows on the apps page, and only for its allowed groups. If not, keep `packages/dashboard` and gate it like `status`.
- **status (and dash, if kept):** `services.oauth2-proxy` on shard as one more OIDC client, with Caddy `forward_auth` to `/oauth2/auth` and `X-Auth-Request-Groups` in place of `Remote-Groups`. `packages/dashboard/app.js` splits on commas already.
- Delete `cors.allowed_origins` for `dash.peeraten.net`. It only served the dashboard's `/userinfo` call.

## Removing Authelia (phase 6)

- Delete `modules/aspects/server/authelia.nix`, `modules/aspects/private/authelia.nix`, `packages/authelia-user-hash.nix` and the Authelia vhosts.
- Delete the sops keys `autheliaJwtSecret`, `autheliaSessionSecret`, `autheliaStorageKey`, `autheliaOidcHmacSecret`, `autheliaOidcJwksKey` and `<name>PasswordHash`.
- Registry: remove `oidc.clientSecret` (the pbkdf2 hash), its assertion, and the digest in every service. Change `authelia-oidc-client` to only write the sops secret and rename it to `oidc-client-secret`.
- Rewrite `docs/authelia-oidc.md` as `docs/oidc.md`, and update `den.people` descriptions in `modules/entities/people.nix`.
- Keep the restic snapshot of `/var/lib/authelia-main` for 30 days.

## Phases

| # | Work | Estimate | Done when |
| --- | --- | --- | --- |
| 0 | Disposable local trial | 1 h | First boot and repeat apply verified below. Check apps-page visibility before choosing a dashboard. |
| 1 | Server and runtime modules, deletion guard, invitations and login-code helper | Done locally | Both VM tests below pass. |
| 2 | After separate authorization: shard, SOPS keys, DNS, vhost, backup, monitor | 1 to 2 h | lucas registers a passkey at `id.peeraten.net` through the WAF. |
| 3 | Pilot: Karakeep | 30 min | lucas logs in to his existing Karakeep account through Pocket ID. |
| 4 | Remaining services, in table order | 2 to 3 h, plus one login per person | Every row in the table logs in and keeps its account. |
| 5 | Dashboard and status | 1 to 2 h | Each person sees only their apps; status is gated. |
| 6 | Remove Authelia | 30 min | `nixos-rebuild build` of shard and glass passes with no `authelia` in `grep -r modules packages`. |

## Phase 0: local trial results

Tested a fresh `ghcr.io/pocket-id/pocket-id:v2.19.3` container on loopback,
OpenTofu 1.13.11 and provider 2.6.0 with a synthetic Karakeep client. Use
`APP_URL=http://localhost:<port>`: WebAuthn rejected an IP as the relying party
domain. Disposable files stood in for SOPS; Pocket ID read `STATIC_API_KEY_FILE`
and a transient systemd user unit passed both credentials to OpenTofu.
Separately, evaluating `shard` with dummy paths confirmed that the pinned
NixOS module loads `STATIC_API_KEY_FILE` via systemd and exports `STATIC_API_KEY`
to the server. Nothing was activated.

| Check | Result |
| --- | --- |
| First boot | `GET /healthz` returned 204. Unauthenticated user listing was rejected. Without UI setup the first apply created three resources: group, user and client. |
| Live API | Verified membership, callback, confidential client, one secret and restriction to `karakeep_users`. The [provider](https://github.com/pocket-id/terraform-provider-pocketid/blob/v2.6.0/internal/client/client.go#L519-L523) sends `{"userGroupIds":["<id>"]}` to `PUT /api/oidc/clients/{id}/allowed-user-groups`. |
| Repeatability | `tofu plan -detailed-exitcode` returned 0. Second apply: **0 added, 0 changed, 0 destroyed**. The secret ID stayed the same. Omitting both name fields initially failed because the provider returned empty strings instead of null. |
| Secrets | Neither secret appeared in `.tf.json`. The mode-0600 state contained the supplied client secret but not the API key. |
| Client authentication | Both `client_secret_basic` and `client_secret_post` reached `invalid_grant` with the correct secret and a deliberately invalid code. A wrong secret returned `invalid_client` for both. This was not an end-to-end login. |
| Offboarding | Setting `disabled = true` and clearing groups updated one user in place. Omitting the resource planned one destroy (not applied). |

## Phase 1: NixOS checks

```sh
nix build --no-link \
  '.?submodules=1#checks.x86_64-linux.pocket-id' \
  '.?submodules=1#checks.x86_64-linux.pocket-id-fleet'
```

- [Portable pairing](https://github.com/Keyruu/declarative-runtime/blob/9658d6f0d2cca880253ebd5c6be155c7a4d71b79/services/pocket-id/checks.nix): authenticated first read before 15 parallelizable group creations, live API
  membership and restrictions, credential delivery, state permissions, no-op
  second apply, disable-in-place and rejection of a combined delete and edit.
- [Fleet integration](../tests/pocket-id.nix): synthetic people and service
  records, age-encrypted dummy SOPS data, independent client-secret and API-key
  rotations, the recovery helper and exactly one invitation to local Mailpit.
  No external mail or real credentials were used.
- A separate one-off VM accepted all 10 current client IDs, callback sets,
  PKCE and launch settings from the simulated `shard` config with synthetic
  secrets and no real users. The API confirmed one allowed group per client;
  the second apply was a no-op. This does not test sign-in to the apps.
  The toplevel dry evaluation bypassed SOPS file validation because the
  two real keys have **not** been provisioned. Do not bypass it for deployment.

### Still to verify

1. Test backup recovery and real passkey registration through Caddy and the WAF.
2. Verify account linking, claims and redirects with each real app, starting with Karakeep.
3. Check apps-page visibility for never-opened and callback-free clients and whether self-service recovery can safely exclude admins.
