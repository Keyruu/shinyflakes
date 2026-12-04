# Add an Authelia OIDC client

Authelia on `shard` derives clients from the `oidc-config` quirk instead of
maintaining a separate list of clients. The service's registry entry is the
source for client settings; `den.people` grants access and generates group
membership and authorization policies.

1. **Check the app's settings.** Copy the exact redirect URI, token endpoint
   auth method, scopes, and PKCE settings from the app and its
   [Authelia integration guide](https://www.authelia.com/integration/openid-connect/clients/).
2. **Generate the client secret.** From the Shinyflakes root, with access to
   [SOPS](secrets.md), run the helper with the registry key as its argument:

   ```sh
   nix run '.?submodules=1#authelia-oidc-client' -- service-name
   ```

   The helper writes `service-nameClientSecret` to `secrets.yaml` and prints
   a PBKDF2 digest. Use the actual service key in place of `service-name`.

3. **Configure both sides from the service aspect.** In
   `services.my.<name>.oidc`, set `enable = true`, copy the **digest** into
   `clientSecret`, and set the verified `redirectUris` and per-app options.
   Declare the corresponding `sops.secrets` key and supply the **original
   secret** to the app through a SOPS template. The issuer is
   `https://auth.peeraten.net`; make the app's client ID match the registry.
4. **Grant access.** Add the service key to the appropriate person's
   `service-access` in `modules/aspects/private/people.nix`. The
   [Authelia aspect](../modules/aspects/server/authelia.nix) derives the
   `<service>_access` client policy from those grants. For a new local user,
   `nix run '.?submodules=1#authelia-user-hash' -- username` prompts for their
   password and stores its Argon2 digest in SOPS.
5. **Validate both hosts.** Check the client is generated on `shard`, then build
   `shard` and the service host. When deploying, activate the client on
   `shard` before enabling the app's login redirect. Check sign-in with an
   authorized account before relying on SSO as the only login method.

To inspect generated client IDs without dumping digests or full settings:

```sh
nix eval --json '.?submodules=1#nixosConfigurations.shard.config.services.authelia.instances.main.settings.identity_providers.oidc.clients' \
  --apply 'builtins.map (client: client.client_id)'
```

[Karakeep](../modules/aspects/services/karakeep.nix) reads email from the ID
token rather than userinfo. Its `oidc.claimsPolicy` selects the named claims
policy defined on the Authelia side. Don't assume existing accounts will
link automatically: Immich and Karakeep can link by matching email when
enabled, but Paperless/allauth does not do so by default. Plan account
linking or ownership transfer before switching login methods.
