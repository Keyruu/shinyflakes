{ ... }:
{
  den.aspects.workstation.plymouth = {
    nixos = { self', ... }: {
      boot = {
        plymouth = {
          enable = true;
          # NixOS logo with a chasing light and glitch bursts, see packages/plymouth-nixos-chase
          theme = "nixos-chase-glitch";
          themePackages = [ self'.packages.plymouth-nixos-chase ];
        };

        # Enable "Silent boot"
        consoleLogLevel = 3;
        kernelParams = [
          "quiet"
          "splash"
          "boot.shell_on_fail"
          "udev.log_priority=3"
          "rd.systemd.show_status=auto"
        ];

        # Hide the OS choice for bootloaders.
        # It's still possible to open the bootloader list by pressing any key
        # It will just not appear on screen unless a key is pressed
        loader.timeout = 0;
      };
    };
  };
}
