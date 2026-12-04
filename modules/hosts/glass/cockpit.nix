{
  den.aspects.glass.nixos = {
    services.my.cockpit = {
      title = "Cockpit";
      domain = "glass.lab.keyruu.de";
      proxy.enable = true;
    };
  };
}
