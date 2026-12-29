# Backups stop services, on shard from 03:00 and on glass from 04:00 (see
# services.restic.defaults.hour). Runs have taken up to 51 minutes.
{
  start = "03:00";
  end = "05:00";
  duration = "2h"; # Gatus wants a duration instead of an end
  timezone = "Europe/Berlin";
}
