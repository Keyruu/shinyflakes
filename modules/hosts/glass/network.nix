{ den, ... }:
{
  den.aspects.glass.nixos =
    { ... }:
    let
      # the device's LAN address, declared once in the people registry
      glassLanIp = den.people.lucas.devices.glass.lanIp;
    in
    {
      networking = {
        firewall = {
          enable = true;
          allowedTCPPorts = [
            22
            80
            443
            3010
            3020
          ];
        };

        nameservers = [
          "192.168.100.1"
          "1.1.1.1"
        ];
        defaultGateway = {
          address = "192.168.100.1";
          interface = "eth0";
        };

        interfaces.eth0 = {
          useDHCP = false;
          ipv4.addresses = [
            {
              address = glassLanIp;
              prefixLength = 24;
            }
          ];
        };
      };
    };
}
