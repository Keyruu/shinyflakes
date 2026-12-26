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

    homeManager = {
      imports = [ inputs.nixcord.homeModules.nixcord ];

      programs.nixcord = {
        enable = true;
        discord.phoenix = {
          enable = true;
          clientMod = "sunbird";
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
