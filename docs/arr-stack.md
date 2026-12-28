# The *arr stack on glass

[Open the interactive walkthrough](https://shinyflakes.keyruu.de/#/view/arrGuide/).
Choose **Open details → Properties** on a card for its configuration and source links.

[![Seerr sends requests to Sonarr or Radarr. A download client saves the files, the manager imports them, and Jellyfin scans the library.](https://shinyflakes.keyruu.de/arr-stack.png)](https://shinyflakes.keyruu.de/#/view/arrGuide/)

## Follow a movie request

1. **Request.** [Seerr](../modules/aspects/services/media/seerr.nix) checks
   Jellyfin for existing titles. It sends an approved movie request to Radarr
   with `/data/Movies` as the destination. TV and anime go to Sonarr instead,
   under `/data/Series` and `/data/Anime`.
2. **Choose a release.** Radarr searches its indexers and compares results
   against the quality profile. [Prowlarr](../modules/aspects/services/media/prowlarr.nix)
   can sync indexers to the managers. [Recyclarr](../modules/aspects/services/media/recyclarr.nix)
   syncs quality settings to both managers. Neither downloads the movie.
3. **Download.** Radarr queues a torrent in qBittorrent **or** a Usenet job in
   SABnzbd. The client writes under `/data/downloads`. A completed job is
   not yet a library entry.
4. **Import and play.** Radarr imports the completed file into the movie
   library. Bazarr can add subtitles alongside it. Jellyfin sees the same
   movie under `/media/Movies` and makes it available after a library scan.

The [Nix modules](../modules/aspects/services/media/) define container mounts,
networking, Seerr destinations and Recyclarr settings. The diagram labels
indexer sync and job submission **in app** because the modules alone don't
tell us which indexers, download clients or categories are configured.
Library scan settings and subtitle providers also live in the apps.

## Where did the file go?

| Directory on glass | Who sees it | Path in the container |
| --- | --- | --- |
| `/main/media/downloads` | qBittorrent, SABnzbd, Sonarr, Radarr | `/data/downloads` |
| `/main/media/Movies` | Radarr and Bazarr | `/data/Movies` |
| `/main/media/Movies` | Jellyfin | `/media/Movies` |

If a job finished but the movie is missing, check **Radarr's import history**
first. If Radarr imported it, check the **Jellyfin library path and scan**.
The download clients mount only the downloads subtree for media, while
[Radarr](../modules/aspects/services/media/radarr.nix) and
[Sonarr](../modules/aspects/services/media/sonarr.nix) mount all of
`/main/media` at `/data`. [Jellyfin](../modules/aspects/services/media/jellyfin.nix)
mounts that same root at `/media`.

## Shared network, separate music library

[Gluetun](../modules/aspects/services/media/gluetun.nix) provides a shared
network namespace for Seerr, the managers, Prowlarr, Recyclarr, Bazarr, qui and
both download clients. That's why Recyclarr can reach Sonarr and Radarr on
`localhost` even though each runs in a separate container. The volume mounts,
not Gluetun, make completed downloads visible to the managers.

[Lidarr](../modules/aspects/services/media/lidarr.nix) manages music separately
from Seerr. [Navidrome](../modules/aspects/services/media/navidrome.nix) reads
only `/main/media/Music/library` as `/music`. For a Lidarr import to appear
there, its destination must be inside `/data/Music/library`.
