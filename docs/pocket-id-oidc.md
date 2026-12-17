# Add a Pocket ID OIDC client

Declare the client on the host running the app. Den collects `oidc-config`
records for [Pocket ID on shard](../modules/aspects/server/pocket-id/provisioning.nix).
The reconciler manages users, groups and clients from those declarations.
The issuer is `https://id.peeraten.net`.

[![Den collects OIDC records for Pocket ID on shard.](https://shinyflakes.keyruu.de/den-pipes.png)](https://shinyflakes.keyruu.de/#/view/denPipes/)

[Quirks & pipes on the interactive map](https://shinyflakes.keyruu.de/#/view/denPipes/) · [How Den collects client settings](den.md#quirks-and-pipes)

## Register the app

1. **Check the app's login contract.** Confirm the exact callback URIs
   (including trailing slashes), scopes, client authentication method and
   PKCE support. Keep the existing provider ID and account mappings when
   changing configuration. A different issuer can assign different subjects;
   verify linking and keep a recovery login before disabling another provider.
2. **Enable OIDC in the existing service entry.** For example, for an app
   supporting S256 PKCE and HTTP Basic client authentication:

   ```nix
   {
     services.my.books = {
       title = "Books";
       description = "Browse the shared library and find your next book.";
       domain = "books.example.test";
       oidc = {
         enable = true;
         redirectUris = [ "https://books.example.test/oidc/callback" ];
         requirePkce = true;
         tokenEndpointAuthMethod = "client_secret_basic";
       };
     };
   }
   ```

   The client ID defaults to the service key. Configure the app with that ID,
   issuer, callback, scopes and PKCE settings too. The registry does not
   configure the app's login flow. See [Gatus](../modules/aspects/server/monitoring/gatus.nix)
   for a working example. The service title and domain supply the
   [My Apps](https://id.peeraten.net/settings/apps) launcher. Pocket ID 3 no
   longer shows service descriptions there. Leave admin-only notes separate.
   Add a pinned PNG to `logos` in the provisioning module for its icon.
3. **Share the client secret through [SOPS](secrets.md).** For confidential
   clients, create `<clientId>ClientSecret` once. For the example above, from
   the repo root in fish:

   ```fish
   if not grep -q '^booksClientSecret:' secrets.yaml
       python3 -c 'import json,secrets; print(json.dumps(secrets.token_hex(32)))' | sops set --value-stdin secrets.yaml '["booksClientSecret"]'
   end
   ```

   Declare `sops.secrets.booksClientSecret = { };` on the app host and pass
   it via a credential file or a SOPS template that restarts the app.
   Provisioning on `shard` reads the same secret at runtime. Never put its
   value in Nix. Public clients use `tokenEndpointAuthMethod = "none"`, PKCE
   and no client secret.
4. **Grant access.** Add the service key to each intended person's
   `service-access` in `modules/aspects/private/people.nix`. Each client
   requires its own `<service>_users` group (hyphens become underscores).
   Only set `oidc.allUsers = true` for services open to every active managed
   account, including future ones. Disabled users have no groups. Managed
   email addresses are marked verified, so check them before granting access.

## Verify

Inspect client IDs without printing credentials or identities:

```sh
nix eval --json '.?submodules=1#nixosConfigurations.shard.config.services.pocket-id.runtime.client' \
  --apply 'cs: builtins.map (c: c.client_id) (builtins.attrValues cs)'
```

Evaluate both hosts and run the fleet test. After deployment, check
`declarative-pocket-id.service` on `shard` and test sign-in with an authorized
account before relying on SSO. Confirm that an ungranted user cannot open the
app directly. Removing or renaming a managed object can trigger the runtime's
destruction guard; disable accounts in place with `pocketId.disabled`.
