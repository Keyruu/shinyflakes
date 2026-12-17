{ ... }:
{
  den.aspects.workstation.ssh.nixos.services.openssh = {
    enable = true;
    openFirewall = false;
    ports = [ 2222 ];
    settings = {
      AllowUsers = [ "lucas" ];
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      DisableForwarding = true;
    };
  };
}
