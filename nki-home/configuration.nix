# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{
  lib,
  config,
  pkgs,
  ...
}:

with lib;
let
  openrazer =
    { pkgs, ... }:
    {
      # Razer stuff
      hardware.openrazer = {
        enable = true;
        users = [ "nki" ];
      };
      environment.systemPackages = with pkgs; [ polychromatic ];
    };
in
{
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
    # Fonts
    ../modules/personal/fonts
    # Encrypted DNS
    ../modules/services/edns
    # Nginx base
    ./nginx.nix
    # Other services
    ../modules/personal/u2f.nix
    ./peertube-runner.nix
    ./deluge.nix
    ./minecraft.nix
    ./satisfactory.nix
    ./forgejo-runner.nix
    ./immich.nix
    openrazer
  ];

  config = mkMerge [
    {
      # Plasma!
      services.desktopManager.plasma6.enable = true;
      environment.systemPackages = with pkgs; [
        kdePackages.qtwebsockets
      ];
    }
    {
      # Kernel
      boot.kernelPackages = pkgs.linuxKernel.packages.linux_zen;
      # Memtest86+ as a boot entry.
      boot.loader.systemd-boot.memtest86.enable = true;

      ## Encryption
      # Kernel modules needed for mounting USB VFAT devices in initrd stage
      common.linux.luksDevices.root = "/dev/disk/by-uuid/7c6e40a8-900b-4f85-9712-2b872caf1892";
      common.linux.sops.enable = true;
      common.linux.sops.file = ./secrets.yaml;

      # Nix cache server
      sops.secrets."nix-cache/private-key" = { };
      nki.services.nix-cache = {
        enableServer = true;
        privateKeyFile = config.sops.secrets."nix-cache/private-key".path;
        sslCertificate = ./cert.pem;
        sslCertificateKey = config.sops.secrets."nginx/key.pem".path;
      };

      sops.secrets."nix-build-farm/private-key" = {
        mode = "0400";
      };
      services.nix-build-farm.hostname = "home";
      services.nix-build-farm.privateKeyFile = config.sops.secrets."nix-build-farm/private-key".path;

      # Networking
      common.linux.networking = {
        hostname = "kagamiPC"; # Define your hostname.
        networks = {
          "10-wired" = {
            match = "enp*";
            isRequired = true;
          };
          "20-wireless".match = "wlan*";
        };
        dnsServers = [ "127.0.0.1" ];
      };
      nki.services.edns.enable = true;
      nki.services.edns.ipv6 = true;
      ## DTTH Wireguard
      #
      sops.secrets."wg-dtth/private-key" = {
        owner = "root";
        group = "systemd-network";
        mode = "0640";
      };
      sops.secrets."wg-dtth/preshared-key" = {
        owner = "root";
        group = "systemd-network";
        mode = "0640";
      };
      systemd.network.netdevs."10-wg-dtth" = {
        netdevConfig = {
          Kind = "wireguard";
          Name = "wg-dtth";
          MTUBytes = "1280";
        };
        wireguardConfig = {
          PrivateKeyFile = config.sops.secrets."wg-dtth/private-key".path;
        };
        wireguardPeers = [
          {
            PublicKey = "+7iI4jwmM1Qr+/DKB1Hv8JgFkGu7lSV0PAoo+O5d3yQ=";
            PresharedKeyFile = config.sops.secrets."wg-dtth/preshared-key".path;
            AllowedIPs = [
              "100.64.0.0/10"
              "fd00::/106"
            ];
            Endpoint = "vpn.dtth.ch:51820";
            PersistentKeepalive = 25;
          }
        ];
      };
      systemd.network.networks."wg-dtth" = {
        matchConfig.Name = "wg-dtth";
        address = [
          "100.73.146.80/32"
          "fd00::33:105b/128"
        ];
        DHCP = "no";
        routes = [
          {
            Destination = "100.64.0.0/10";
            Scope = "link";
          }
          { Destination = "fd00::/106"; }
        ];
      };

      # Define a user account.
      common.linux.username = "nki";
      services.getty.autologinUser = "nki";

      ## Hardware
      # Peripherals
      hardware.opentabletdriver.enable = true;
      # Enable razer daemon
      hardware.openrazer.enable = true;
      hardware.openrazer.keyStatistics = true;
      hardware.openrazer.verboseLogging = true;

      # Mounting disks!
      fileSystems =
        let
          ntfsMount = path: {
            device = path;
            fsType = "ntfs";
            options = [
              "rw"
              "uid=${toString config.users.users.nki.uid}"
              "nofail"
            ];
          };
        in
        {
          "/mnt/Data" = ntfsMount "/dev/disk/by-uuid/A90680F8BBE62FE3";
          "/mnt/Stuff" = ntfsMount "/dev/disk/by-uuid/717BF2EE20BB8A62";
          # "/mnt/Shared" = ntfsMount "/dev/disk/by-uuid/76AC086BAC0827E7";
          "/mnt/osu" = ntfsMount "/dev/disk/by-uuid/530D3E1648CD1C26";
        };

      # PAM
      personal.u2f.enable = true;

      # This value determines the NixOS release from which the default
      # settings for stateful data, like file locations and database versions
      # on your system were taken. It‘s perfectly fine and recommended to leave
      # this value at the release version of the first install of this system.
      # Before changing this value read the documentation for this option
      # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
      system.stateVersion = "22.11"; # Did you read the comment?

      # tinc network
      sops.secrets."tinc/ed25519-private-key" = { };
      services.my-tinc = {
        enable = true;
        hostName = "home";
        ed25519PrivateKey = config.sops.secrets."tinc/ed25519-private-key".path;
        bindPort = 6565;
      };

      # Music server
      services.navidrome.enable = true;
      services.navidrome.settings = {
        Address = "11.0.0.2";
        MusicFolder = "/mnt/Stuff/Music";
      };
      systemd.services.navidrome.serviceConfig.BindReadOnlyPaths = lib.mkAfter [ "/etc" ];
      networking.firewall.allowedTCPPorts = [
        4533
        8000
      ];

      # Printers
      services.printing.enable = true;

      # mpd
      services.mpd = {
        enable = true;
        user = "nki";
        startWhenNeeded = true;
        settings.audio_output = [
          {
            type = "pipewire";
            name = "pipewire_local";
            dsd = "yes";
          }
        ];
      };
      systemd.services.mpd.environment = {
        # https://gitlab.freedesktop.org/pipewire/pipewire/-/issues/609
        XDG_RUNTIME_DIR = "/run/user/1000"; # User-id 1000 must match above user. MPD will look inside this directory for the PipeWire socket.
      };
      sops.secrets."scrobble/lastfm" = { };
      sops.secrets."scrobble/listenbrainz" = { };
      services.mpdscribble = {
        enable = true;
        endpoints."last.fm" = {
          username = "natsukagami";
          passwordFile = config.sops.secrets."scrobble/lastfm".path;
        };
        endpoints."listenbrainz" = {
          username = "natsukagami";
          passwordFile = config.sops.secrets."scrobble/listenbrainz".path;
        };
      };

      programs.virt-manager.enable = true;
      users.groups.libvirtd.members = [ "nki" ];
      virtualisation.libvirtd.enable = true;

      virtualisation.spiceUSBRedirection.enable = true;

      # Virtualbox
      virtualisation.virtualbox.host.enable = false;
      users.extraGroups.vboxusers.members = [ "nki" ];
    }
    {
      # PostgreSQL
      services.postgresql.enable = true;
      services.postgresql.package = pkgs.postgresql_18;
    }
    {
      services.jellyfin = {
        enable = true;
      };
      nki.nginx.hosts."jellyfin" = {
        locations."/" = {
          proxyPass = "http://127.0.0.1:8096";
          proxyWebsockets = true;
        };
      };
      # Shoko anime server
      virtualisation.oci-containers.containers.shoko-server = {
        image = "ghcr.io/shokoanime/server:latest";
        autoStart = true;
        ports = [ "127.0.0.1:8111:8111" ];
        pull = "newer";
        volumes = [
          "/home/nki/.local/share/shoko:/home/shoko/.shoko"
          "/mnt/Data/Anime/Shoko:/mnt/anime"
          "/mnt/Data/Anime:/mnt/import"
        ];
        environment.TZ = "Europe/Zurich";
      };
      systemd.services.jellyfin = {
        requires = [ "podman-shoko-server.service" ];
        after = [ "podman-shoko-server.service" ];
      };
    }
    {
      # LLM poop
      services.ollama = {
        enable = true;
        package = pkgs.ollama-rocm;
        loadModels = [ ];
        # acceleration = "rocm";
        host = "[::]";
      };
      systemd.services.ollama = {
        serviceConfig.LimitMEMLOCK = "${toString (16 * 1024 * 1024 * 1024)}";
      };
      sops.secrets."open-webui/env" = { };
      virtualisation.oci-containers.containers.open-webui = {
        image = "ghcr.io/open-webui/open-webui:main";
        autoStart = true;
        ports = [ "5689:8080" ];
        pull = "newer";
        volumes = [ "open-webui:/app/backend/data" ];
        environmentFiles = [
          config.sops.secrets."open-webui/env".path
        ];
      };
      systemd.services.${config.virtualisation.oci-containers.containers.open-webui.serviceName} = {
        requires = [ "ollama.service" ];
        after = [ "ollama.service" ];
      };
      networking.firewall.allowedTCPPorts = [ 5689 ];
      # services.open-webui = {
      #   enable = true;
      #   port = 5689;
      #   openFirewall = true;
      #   host = "127.0.0.1";
      #   environment = {
      #     ANONYMIZED_TELEMETRY = "False";
      #     DO_NOT_TRACK = "True";
      #     SCARF_NO_ANALYTICS = "True";
      #     ENV = "prod";
      #     # ENABLE_SIGNUP = "false";
      #   };
      # };
      # systemd.services.open-webui.path = [
      #   pkgs.ffmpeg
      # ];
      nki.nginx.hosts."llm" = {
        locations."/" = {
          proxyPass = "http://127.0.0.1:5689";
          proxyWebsockets = true;
        };
      };
      environment.systemPackages = [ pkgs.nvtopPackages.amd ];
    }
    # Vial keyboard
    {
      environment.systemPackages = [ pkgs.vial ];
      services.udev.packages = [ pkgs.vial ];
    }

    # Anime game
    {
      programs.anime-game-launcher.enable = true;
    }

    # Invidious
    (
      let
        port = 39876;
        companionPort = port + 1;
      in
      {
        sops.secrets."invidious/env" = { };
        sops.secrets."invidious/extra-settings" = {
          mode = "0444";
        };
        services.postgresql.ensureDatabases = [ ];
        services.invidious = {
          enable = true;
          address = "127.0.0.1";
          port = port;
          sig-helper.enable = false;
          http3-ytproxy.enable = true;

          database.createLocally = true;
          settings.db.user = "invidious";
          settings.invidious_companion = [
            { private_url = "http://localhost:${builtins.toString companionPort}/companion"; }
          ];
          extraSettingsFile = config.sops.secrets."invidious/extra-settings".path;
        };
        systemd.services.invidious.serviceConfig.ReadOnlyPaths = [
          config.sops.secrets."invidious/extra-settings".path
        ];
        virtualisation.oci-containers.containers.invidious-companion = {
          image = "quay.io/invidious/invidious-companion:latest";
          ports = [ "127.0.0.1:${builtins.toString companionPort}:8282" ];
          volumes = [
            "companioncache:/var/tmp/youtubei.js:rw"
          ];
          environmentFiles = [ config.sops.secrets."invidious/env".path ];
        };
        nki.nginx.hosts."invidious" = {
          locations."/" = {
            proxyPass = "http://127.0.0.1:${builtins.toString port}";
            proxyWebsockets = true;
          };
        };
      }
    )

    # headscale-tool
    {
      sops.secrets."headscale/hs-key" = { };
      sops.secrets."acme/kagamipc-dtth-space" = { };
      services.dtth-headscale-api-server = {
        enable = true;
        config = {
          hsHost = "https://hs.dtth.ch";
          baseDomain = "dtth.space";
          hsKeyFile = config.sops.secrets."headscale/hs-key".path;
          cloudflareTokenFile = config.sops.secrets."acme/kagamipc-dtth-space".path;
          caCode = "letsencrypt";
          accountEmail = "nki@nkagami.me";
          tosAgree = true;
        };
      };
    }

    # kanji-drill
    (
      let
        port = 49751;
      in
      {
        services.kanji-drill = {
          enable = true;
          port = port;
          rpId = "drill.kagamipc.dtth.space";
          settings.http.session_secret_file = "${config.services.kanji-drill.dataDir}/session.secret";
        };
        nki.nginx.hosts."drill" = {
          locations."/" = {
            proxyPass = "http://127.0.0.1:${builtins.toString port}";
            proxyWebsockets = true;
          };
        };
      }
    )
  ];
}
