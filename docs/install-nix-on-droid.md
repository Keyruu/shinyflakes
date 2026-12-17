# Set up the Nix-on-Droid terminal

This uses the upstream Nix-on-Droid app on ARM64 Android, not a custom ROM.
[`modules/phone.nix`](../modules/phone.nix) defines a phone-specific
configuration: `nixOnDroidConfigurations.default`.

1. Install [Nix-on-Droid from F-Droid](https://f-droid.org/packages/com.termux.nix/)
   and finish its first-run bootstrap. Clone or copy this repo to the phone
   with both submodules and the tracked `.tack/` directory. If Git is missing,
   use `nix shell nixpkgs#git` for the first switch; afterward the phone config
   installs Git.

2. Activate from the phone's checkout. If Git reports an ownership error, see
   [Git ownership on shared storage](#git-ownership-on-shared-storage).

   ```sh
   nix-on-droid switch --flake '.?submodules=1'
   ```

3. Reopen the app to start Fish and reload the terminal keys. Activation sets
   Maple Mono Normal NL Nerd Font and writes a real `~/.termux/termux.properties`
   file, not a symlink into `/nix/store`. An existing file is backed up once to
   `termux.properties.bak`; future switches replace the managed file. Check
   that **DRAWER**, **sesh**, **prev**, **next**, **zoom**, and **detach** appear.
   The Android UI behavior still needs an on-device test.

4. In Android's Tailscale app, select the alternate server
   `https://headscale.peeraten.net` and sign in as the workstation owner.
   Authorize the phone's SSH public key on `powder` and keep the private key
   outside the Nix store. The alias uses `powder.cove.peeraten.net:2222`;
   Tailmux forwards it to loopback, not the LAN or work network.
   Run `ssh powder` and independently verify the server's host-key fingerprint
   on first connect. On `powder`, run `zellij list-sessions`, then
   `zellij attach <existing-session-name>`.

## Git ownership on shared storage

If Git says the repository is owned by a different user, trust only the
specific checkout paths whose contents you control. Run these commands
from the checkout on the phone:

```sh
git config --global --add safe.directory "$PWD"
git config --global --add safe.directory "$PWD/modules/aspects/agents"
git config --global --add safe.directory "$PWD/modules/aspects/private"
```

Retry the switch. Home Manager manages the exceptions afterward for the
configured checkout at `/storage/emulated/0/Syncthing/shinyflakes`.

## Everyday use

- `storage` goes to `/storage/emulated/0`. `rebuild` switches the Syncthing
  checkout from anywhere; use the explicit switch command for other paths.
- The first key row opens the drawer, switches sessions or tabs, and lets you
  zoom or detach. The shortcuts assume the workstation's Zellij bindings and
  its default locked mode. Detach leaves the remote session running.
- Mosh is installed as a client only. The Tailmux SSH forward is TCP-only;
  it does not carry Mosh's UDP sessions.
