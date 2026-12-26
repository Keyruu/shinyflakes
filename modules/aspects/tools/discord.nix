{ den, inputs, ... }:
{
  den.aspects.tools.discord = {
    includes = [
      (den.batteries.unfree [
        "discord-phoenix"
        "discord-phoenix-unwrapped"
        "discord-phoenix-payload"
        "discord-phoenix-icons"
      ])
    ];

    homeManager = { lib, options, ... }: {
      imports = [ inputs.nixcord.homeModules.nixcord ];

      programs.nixcord = {
        enable = true;
        discord.phoenix = {
          enable = true;
          clientMod = "sunbird";
          # nixcord's external-launcher.patch no longer applies to this sunbird
          # rev (upstream added set_app_icon below claim_startup). Carry a
          # rebased copy only for this rev; warns and falls back once nixcord
          # moves sunbird on.
          sunbird.package =
            let
              upstream = options.programs.nixcord.discord.phoenix.sunbird.package.default;
              brokenRev = "f4466b340b33699de92cbc9cebd42558ae84b85d";
            in
            if upstream.src.rev == brokenRev then
              upstream.overrideAttrs (old: {
                patches = [ ./sunbird-external-launcher.patch ] ++ lib.drop 1 old.patches;
              })
            else
              lib.warn "sunbird moved past ${brokenRev}; drop the patch override in modules/aspects/tools/discord.nix" upstream;
        };
        config.plugins.sunbird = {
          call-timer.enable = true;
          fakenitro.enable = true;
          fix-embeds.enable = true;
          no-ads.enable = true;
          no-f1.enable = true;
          no-telemetry.enable = true;
          notification-volume.enable = true;
          better-folders = {
            enable = true;
            plainFolderIcons = true;
          };
          silent-typing.enable = true;
          no-reply-mention.enable = true;
          anonymise-file-names.enable = true;
        };
      };

      xdg.mimeApps.defaultApplications."x-scheme-handler/discord" = "com.discord.libdiscord.desktop";
    };
  };
}
