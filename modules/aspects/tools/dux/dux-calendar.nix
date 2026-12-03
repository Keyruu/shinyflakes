{ inputs, ... }:
{
  den.aspects.tools.dux.calendar.homeManager =
    {
      config,
      lib,
      inputs',
      ...
    }:
    let
      cfg = config.programs.dank-calendar;
      # every vdirsyncer-synced account dir becomes one dcal local account (local:<name>)
      synced = lib.filterAttrs (_: a: a.vdirsyncer.enable) config.accounts.calendar.accounts;
    in
    {
      imports = [ inputs.dux-calendar.homeModules.default ];

      programs.dank-calendar = {
        enable = true;
        # module default rebuilds against our pkgs; the flake's own build hits nix-cache.duxlabs.dev
        package = inputs'.dux-calendar.packages.default;
        systemd.enable = true;
      };

      # dcal keeps accounts in its sqlite db, not a config file. `account add local` is
      # idempotent (skips existing ids), so this only adds missing ones; never removes.
      home.activation.dcalAccounts = lib.hm.dag.entryAfter [ "writeBoundary" ] (
        lib.concatStrings (
          lib.mapAttrsToList (name: a: ''
            # wait for the first vdirsyncer sync: on an empty dir dcal would seed a stray Calendar.ics
            if [ -n "$(find ${lib.escapeShellArg a.local.path} -mindepth 2 -maxdepth 2 -name '*.ics' -print -quit 2>/dev/null)" ]; then
              run ${lib.getExe cfg.package} account add local ${lib.escapeShellArg a.local.path} --name ${lib.escapeShellArg name} \
                || warnEcho "dcal: could not add calendar account ${name}"
            fi
          '') synced
        )
      );
    };
}
