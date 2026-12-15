# Fetch only the icons used in the map, not the entire dashboard-icons catalog.
{ fetchurl }:
let
  base = "https://raw.githubusercontent.com/homarr-labs/dashboard-icons/a3b1928ca23eb004d33577c7473474aeb0d58bef";
  icon =
    path: hash:
    fetchurl {
      url = "${base}/${path}";
      inherit hash;
    };
in
{
  license = icon "LICENSE" "sha256-5YqPpXeB0dxxWLMztoyZRhAx/Swl370j6sFajphMrlY=";
  images = {
    actualbudget = icon "svg/actual-budget.svg" "sha256-bsZiGo0LafYi/xDX+VeiKflZ2U1LyMXjWGrr5xySJAc=";
    backblaze = icon "svg/backblaze.svg" "sha256-/9jOhQi2qPqmvluo5HDBvYeNmyf+e4sKDvP0etn/v0E=";
    backrest = icon "svg/backrest.svg" "sha256-YZbXAKuBeucuR7WAa/zhRRony5ZU2aUZev9GXrVsQI4=";
    bazarr = icon "svg/bazarr.svg" "sha256-tCd37mIt34Ws4V2+mnDUcaLKNk50XHPqRn2joKdYYWI=";
    blocky-ui = icon "svg/blocky.svg" "sha256-zjv6ZjBvuFjadpV1Os8Rj32ydGngGJxfttmjI1mcS80=";
    caddy = icon "svg/caddy.svg" "sha256-xZ8tZrXEA4Ylo4sZ6dJ95j1jncgOVoZf+PktfU2jlB8=";
    calibre-web = icon "svg/calibre-web.svg" "sha256-Ve/aG9bqHTJkRM549mq+Ke9z7AAp68xmnsknevyavmw=";
    changedetection = icon "svg/changedetection.svg" "sha256-3Pgm/xelBcAP6MJWpXgWeciyK3YdbsyFro/CRK33dWE=";
    cloudflare = icon "svg/cloudflare.svg" "sha256-jRiABG7SI/+0ymYNT1LP+YbW2zEOJdh82C7M0CS0YfU=";
    cockpit = icon "svg/cockpit.svg" "sha256-cgfa2ygMoTo34W6NFeBigyexvGFnODD2Qax2QbwnCMo=";
    copyparty = icon "svg/copyparty.svg" "sha256-3gXFpBW2y1FIdTwSYRePrDdsWiWy7QeYdJKOGDHfV5g=";
    dispatcharr = icon "svg/dispatcharr.svg" "sha256-0IjWhZZFcpE0lsMnuEuSCKly+BtnPSz94xy63CRNT3A=";
    esphome = icon "svg/esphome.svg" "sha256-/HkTZbv65Fo/FWyUf0LlhwVoTPrfc8/7zcLCSUGByLA=";
    forgejo = icon "svg/forgejo.svg" "sha256-rFqblD/6KwswWk6iHdi3VkyKjswI0uPWEnT35hlz56U=";
    gatus = icon "svg/gatus.svg" "sha256-kB4HLK/TDC1ZoXEHdKlz6YNwadUuN/6WlXT9uzQrRQE=";
    glance = icon "svg/glance.svg" "sha256-/2wEV4BLZ1kZ1soPr4JWo54kEw2xW1jP5FZ2HLlhtKQ=";
    gotify = icon "png/gotify.png" "sha256-ndU9MydmUjWNuIHtfX3MSxci7ig+h3FpkxatuSBi5GI=";
    headscale = icon "svg/headscale.svg" "sha256-LtdKjuqmlE2kwn0vXm4Xv+uSXPlx3qMOcAsyeFX31zc=";
    hermes = icon "svg/hermes-agent-alt.svg" "sha256-X6lNhrKNJ9N1x7CSC9PrXNtZxDgr0Sll4fhOOuhHsYY=";
    home-assistant = icon "svg/home-assistant.svg" "sha256-FGs2a4wJUCdCAlxLyk4Cno5KGyd9uDfVmiO5OUDr4OA=";
    hytale = icon "png/hytale.png" "sha256-pBATM9a3+b2fRlo0kFGaoWe/YABcEI6X80TrrmNdnio=";
    immich = icon "svg/immich.svg" "sha256-pdSkOJnmP/x+lyRgNPf2PN/cQQqoA8VxPVRSkGAcTYk=";
    isponsorblocktv = icon "svg/sponsorblock.svg" "sha256-LAQELOUrIthTJK5S3JYCF7wBNvmgFnPqmtw6+MyMB74=";
    jellyfin = icon "svg/jellyfin.svg" "sha256-f1PPCD27MRnsjFrL2AScUDMidhfkYVQPcFkawQkSQwY=";
    karakeep = icon "svg/karakeep.svg" "sha256-KeEmIa4ymHglxLhMdK+2cnZsXVMnXBvGr9NB7svg+rQ=";
    koito = icon "svg/koito.svg" "sha256-9ctF9OPPUbEn6I9EyI/XffnCKDRmxzXIvq/Q7oarnks=";
    lidarr = icon "svg/lidarr.svg" "sha256-L1X2lFCgygNiHodVDoHsD2eYxKV4tU5LmIqacjSoNkc=";
    matrix = icon "svg/matrix.svg" "sha256-riyL+sPIklJ0qrcyZHcuzH6gTF+k99CKIjuB8x1KJWM=";
    matter = icon "svg/matter.svg" "sha256-do58XiXw5CMT5SBxI7McyeKfNrL0z23zhwd7CY8Zurs=";
    mqtt = icon "svg/mqtt.svg" "sha256-z69mzqTUU+Cu1fw/pVJhaDjoet7OYtIzYD0YPSRaE9s=";
    multi-scrobbler = icon "svg/multi-scrobbler.svg" "sha256-9sM3+ERIxilPVlaaPf0mmwBaMbAixZrcIvrizGtyUuc=";
    music-assistant = icon "svg/music-assistant.svg" "sha256-Q2A7xPBg88m/RqImohKbMqNZV6/tRgs/7k8IREXUQAM=";
    navidrome = icon "svg/navidrome.svg" "sha256-zYkRWBwRc8Bpba2usC+bsusf87a99cZMSbkPfLcCdM8=";
    nginx = icon "svg/nginx.svg" "sha256-OGDw05nkj8qjDysh081eDWkyZxQPHijLLTQZgauNL0w=";
    openthread = icon "svg/thread.svg" "sha256-00ggZPcy5B9Tgz8l792w3JCxkSidY1IFEQtCm5DcOpc=";
    paperless = icon "svg/paperless-ngx.svg" "sha256-rD9pCxUb3xTha+vqUnIReLN/9hmGYKEljslEXq+yuNA=";
    print = icon "svg/printer.svg" "sha256-bUNqpkmiAhWhSeat+M61jnrvRg0TkdOz7497pv9PhTw=";
    prowlarr = icon "svg/prowlarr.svg" "sha256-zXc2vO9lUK2FPlnU1yBflunbiuRL6VfKW36ucEb1vGc=";
    qbittorrent = icon "svg/qbittorrent.svg" "sha256-3GpeIIea03tuk2fMyRQ/35A1H0DrCMIAzX0AP/GxwnU=";
    radarr = icon "svg/radarr.svg" "sha256-w9B+zfq0MsqX8mzwH+Btv8CZO1y2CTgns94cdCGm+5U=";
    radicale = icon "svg/radicale.svg" "sha256-gFC+Re6xo/zoCV2Ax0DWBVwm48tZ0QWIum/TOSz41Nc=";
    recyclarr = icon "svg/recyclarr.svg" "sha256-UV1ZVPOwtV1gUp4DRn0TZ41zORrj04qUFE0bJuzQL9U=";
    sabnzbd = icon "svg/sabnzbd.svg" "sha256-ElP9YuMQ8sfENgAqeGS4E1ZUog02shd+OQBUL8+El7A=";
    scrutiny = icon "svg/scrutiny.svg" "sha256-jjkAYzs1mfvtBWrOStQggBS6i1mBdWrGiLE++TNoyNM=";
    seerr = icon "svg/seerr.svg" "sha256-sS5d/WQdlhz7aDYNoz/iiHO5Xqm2TCMjPVuHo3y/pMQ=";
    silo = icon "svg/silo-server.svg" "sha256-Q6IUioz1ACE4M/ZUab57ihMxdp2SRAG+hkky1Ab5Qek=";
    sonarr = icon "svg/sonarr.svg" "sha256-pd6+VlKB6xa3RtdbnOcuIvL7FcGbT1VCj99iuEvnkwY=";
    speedtest-tracker = icon "png/speedtest-tracker.png" "sha256-yjcag9csBFjHK3DvugK0Rx7EYuWDh8ZJFYUK4gP1F0g=";
    terraria = icon "png/terraria.png" "sha256-kfizO6DocFO0LvWYtKqX6QUgNNS1PaQ5SXIaFp+Wm/E=";
    tidaloader = icon "svg/tidal.svg" "sha256-AI4VG2ftCKMzNamdrMnOD+RAxW7oFUwM7wrIwoxyKs0=";
    tranquil-pds = icon "svg/bluesky.svg" "sha256-DPra4pKDoB0gI/GhP9nad5NZIcYYXU7vD1KqLQFHoU0=";
    zigbee2mqtt = icon "svg/zigbee2mqtt.svg" "sha256-VoKVJi5MGrqvCi0p9rDMxSKOxioH6O5qyoh5kEigtFs=";
  };
}
