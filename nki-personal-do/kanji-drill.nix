{ config, ... }:
let
  hostname = "drill.nkagami.me";
  port = 29238;
in
{
  # traefik
  cloud.traefik.hosts.kanji-drill = {
    host = hostname;
    port = port;
  };

  services.kanji-drill = {
    enable = true;
    port = port;
    rpId = hostname;
    settings.http.session_secret_file = "${config.services.kanji-drill.dataDir}/session.secret";
    sourceUrl = "https://git.dtth.ch/nki/kanji-drill";
  };
}
