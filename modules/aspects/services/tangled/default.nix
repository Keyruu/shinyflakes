{ den, ... }:
{
  # Tangled's self-hosted pieces: a knot stores git; CI is nixbot via
  # tack (../nixbot). bobbin (the appview/index) and the web frontend are not hosted yet.
  den.aspects.services.tangled = {
    includes = [
      den.aspects.services.tangled.knot
      den.aspects.services.tangled.github-mirror
    ];
  };
}
