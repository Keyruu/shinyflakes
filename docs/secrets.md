# SOPS secrets

[`.sops.yaml`](../.sops.yaml) controls which age recipients can decrypt the
root [`secrets.yaml`](../secrets.yaml). To edit the file or rewrap its key,
run SOPS from the checkout with an identity that can already decrypt it.
Never commit private keys or decrypted secrets.

## Give a new host access

1. Get the **public** key for the identity the host will actually use. The
   [server role](../modules/aspects/roles/server.nix) derives its age identity
   from the host's Ed25519 SSH key. With `ssh-to-age` installed, run this on
   the target, or point it at a trusted copy of the target's public key:

   ```sh
   ssh-to-age -i /etc/ssh/ssh_host_ed25519_key.pub
   ```

   The [workstation aspect](../modules/aspects/workstation/secrets.nix)
   instead reads a dedicated age key from `~/.config/sops/age/keys.txt`.
   For a new workstation identity, generate it with `age-keygen` and use
   `age-keygen -y <key-file>` to print the public recipient.

2. Add the public recipient to [`.sops.yaml`](../.sops.yaml) and include it
   in the creation rule that covers `secrets.yaml`. From the repo root, run:

   ```sh
   sops updatekeys secrets.yaml
   ```

3. Before activation, install the matching private key at the path expected
   by the target's configuration and restrict its permissions. During a fresh
   install, stage it at that same path under `/mnt`. Retain the host's SSH
   private key across reinstallations if SOPS uses it; a freshly generated
   key won't decrypt the file addressed to the old one.

## Provision a Glass Tailnet enrollment key

If Glass loses its Tailscale state and the key is used or expired, run this
from the Shinyflakes root with access to SOPS:

```sh
nix run '.?submodules=1#hs-auth-key'
```

This replaces `glassTailnetAuthKey` in `secrets.yaml` without printing the key.
Commit the encrypted change and deploy the same revision to `shard` and `glass`.
Shard imports the new key automatically, and Glass retries enrollment. The
single-use key expires one hour after import. A Glass node that is already
enrolled does not need a new key just to reboot.

## Add a secret for a container

1. Run `sops secrets.yaml` and add a single key for the new value.
2. Declare the key in the service's NixOS aspect and render it into a SOPS
   template. For an environment file, point the container's
   `environmentFiles` at the template's `.path`. Put `restartUnits` on the
   template so changes restart the container:

   ```nix
   sops.secrets.mySecret = { };
   sops.templates."my-service.env" = {
     restartUnits = [ "my-service.service" ];
     content = ''
       SECRET=${config.sops.placeholder.mySecret}
     '';
   };
   ```

   Use the generated Quadlet unit name, including the stack prefix for a
   multi-container stack. See the [Forgejo aspect](../modules/aspects/services/forgejo.nix)
   for a template used as a mounted config file instead of an environment file.
