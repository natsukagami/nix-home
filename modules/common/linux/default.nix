{
  pkgs,
  config,
  lib,
  ...
}:

with lib;
let
  cfg = config.common.linux;

  # Modules
  modules = {
    adb =
      { config, pkgs, ... }:
      mkIf config.common.linux.enable {
        environment.systemPackages = [ pkgs.android-tools ];
        users.users.${config.common.linux.username}.extraGroups = [ "adbusers" ];
      };
    ios =
      { config, pkgs, ... }:
      mkIf config.common.linux.enable {
        services.usbmuxd.enable = true;
        services.usbmuxd.package = pkgs.usbmuxd2;
        environment.systemPackages = with pkgs; [
          libimobiledevice
          ifuse
        ];
        users.users.${config.common.linux.username}.extraGroups = [ config.services.usbmuxd.group ];
        systemd.network.networks."05-ios-tethering" = {
          matchConfig.Driver = "ipheth";
          networkConfig.DHCP = "yes";
          linkConfig.RequiredForOnline = "no";
        };
      };

    graphics =
      { config, pkgs, ... }:
      {
        hardware.graphics.enable = true;
        hardware.graphics.enable32Bit = true;
        # Monitor backlight
        hardware.i2c.enable = true;
        services.ddccontrol.enable = true;
        environment.systemPackages = [
          pkgs.luminance
          pkgs.ddcutil
        ];
      };

    accounts =
      { pkgs, ... }:
      mkIf config.common.linux.enable {
        environment.systemPackages = [
          pkgs.glib
          (pkgs.gnome-control-center or pkgs.gnome.gnome-control-center)
        ];
        services.accounts-daemon.enable = true;
        services.gnome.gnome-online-accounts.enable = true;
        # programs.evolution.enable = true;
        # programs.evolution.plugins = with pkgs; [ evolution-ews ];
        # services.gnome.evolution-data-server.enable = true;
        # services.gnome.evolution-data-server.plugins = with pkgs; [ evolution-ews ];
      };

    wlr =
      { lib, config, ... }:
      mkIf config.common.linux.enable {
        console.enable = true;
        services.displayManager.enable = false;
        systemd.services.display-manager.enable = false;
        # swaync disable notifications on screencast
        xdg.portal.wlr.settings.screencast = {
          exec_before = ''which swaync-client && swaync-client --inhibitor-add "xdg-desktop-portal-wlr" || true'';
          exec_after = ''which swaync-client && swaync-client --inhibitor-remove "xdg-desktop-portal-wlr" || true'';
        };

        # Niri stuff
        # https://github.com/epireyn/niri-flake/blob/main/docs.md
        programs.niri.enable = true;
        programs.niri.package = pkgs.niri;
        # Override gnome-keyring disabling
        services.gnome.gnome-keyring.enable = lib.mkForce false;
        systemd.user.services.niri-flake-polkit.enable = false;
        # ydotool
        programs.ydotool.enable = true;
        users.extraGroups.${config.programs.ydotool.group}.members = [ cfg.username ];

        # GPU recorder
        programs.gpu-screen-recorder.enable = true;

      };

    logitech =
      { lib, pkgs, ... }:
      mkIf cfg.hardware.logitech.enable (
        if lib.hasPrefix "26.05" lib.version then
          { }
        else
          {
            hardware.logitech.wireless.enable = true;
            programs.solaar.enable = true;
            programs.solaar.userService.enable = true;
            # systemd.user.services.solaar.requires = [ "tray.target" ];
            # systemd.user.services.solaar.after = [ "tray.target" ];
          }
      );

    keyboards =
      { pkgs, ... }:
      mkIf cfg.hardware.keyboards.enable {
        services.udev.packages = [
          pkgs.keychron-udev-rules
          (pkgs.writeTextDir "/etc/udev/rules.d/50-hhkb.rules" ''
            KERNEL=="hidraw*", ATTRS{idVendor}=="04fe", MODE="0660", GROUP="input"
          '')
          (pkgs.writeTextDir "/etc/udev/rules.d/69-sayodevice.rules" ''
            SUBSYSTEM=="hidraw", ATTRS{idVendor}=="8089", MODE="0660", GROUP="input", TAG+="uaccess"
            SUBSYSTEM=="usb", ATTR{idVendor}=="8089", MODE="0660", GROUP="input", TAG+="uaccess"
          '')
        ];
      };

    kwallet =
      { pkgs, lib, ... }:
      mkIf cfg.enable {
        environment.systemPackages = [ pkgs.kdePackages.kwallet ];
        services.dbus.packages = [ pkgs.kdePackages.kwallet ];
        xdg.portal = {
          extraPortals = [ pkgs.kdePackages.kwallet ];
        };
      };

    virtualisation =
      { pkgs, ... }:
      mkIf cfg.enable {
        virtualisation.podman = {
          enable = true;
          extraPackages = [ pkgs.slirp4netns ];
          dockerCompat = true;
          defaultNetwork.settings.dns_enabled = true;
        };

        # For quadlets
        environment.etc."systemd/user-generators/podman-user-generator".source =
          "${pkgs.podman}/lib/systemd/user-generators/podman-user-generator";

        virtualisation.oci-containers.backend = "podman";
      };

    nix-ld =
      { pkgs, ... }:
      {
        programs.nix-ld = {
          enable = true;
          libraries = with pkgs; [
            (ncurses.override { withTermlib = true; })
            llvmPackages.libcxx
            gcc
            glibc
            sqlite
          ];
        };
      };
  };

  rt-audio =
    { pkgs, ... }:
    mkIf cfg.enable {
      security.rtkit.enable = true;

      # Real time configurations
      boot.kernel.sysctl = {
        "vm.swappiness" = 10;
        "fs.inotify.max_user_watches" = 524288;
      };
      security.pam.loginLimits = [
        {
          domain = "@audio";
          item = "rtprio";
          type = "-";
          value = "90";
        }
        {
          domain = "@audio";
          item = "memlock";
          type = "-";
          value = "unlimited";
        }
      ];
    };

  tailscale =
    { config, ... }:
    {
      options.common.linux = {
        tailscale = {
          firewall.allowPorts = mkOption {
            type = types.listOf types.port;
            description = "List of ports to allow tailscale to pass through";
            default = [ ];
          };
        };
      };
      config =
        let
          cfg = config.common.linux.tailscale;
        in
        {
          # Enable tailscale
          services.tailscale.enable = true;
          networking.firewall.interfaces."tailscale0" = {
            allowedUDPPorts = cfg.firewall.allowPorts;
            allowedTCPPorts = cfg.firewall.allowPorts;
          };
        };
    };

  # I fucking hate discord
  discord =
    { ... }:
    {
      nixpkgs.config.permittedInsecurePackages = [ "openssl-1.1.1w" ];
    };
in
{
  imports = with modules; [
    ./audio.nix
    ./sops.nix
    ./lanzaboote.nix

    adb
    ios
    discord
    graphics
    wlr
    logitech
    keyboards
    kwallet
    virtualisation
    accounts
    rt-audio
    nix-ld
    tailscale
  ];

  options.common.linux = {
    enable = mkOption {
      type = types.bool;
      description = "Enable the common settings for Linux personal machines";
      default = pkgs.stdenv.hostPlatform.isLinux;
    };

    luksDevices = mkOption {
      type = types.attrsOf types.str;
      description = "A mapping from device mount name to its path (/dev/disk/...) to be mounted on boot";
      default = { };
    };

    hardware = {
      logitech.enable = mkOption {
        type = types.bool;
        description = "Enable the logitech modules";
        default = true;
      };
      keyboards.enable = mkOption {
        type = types.bool;
        description = "Enable the keyboard modules";
        default = true;
      };
    };

    networking = {
      hostname = mkOption {
        type = types.str;
        description = "Host name for your machine";
      };
      country = mkOption {
        type = types.str;
        description = "Wireless country code";
        default = "CH";
      };
      dnsServers = mkOption {
        type = types.listOf types.str;
        description = "DNS server list";
        default = [
          "1.1.1.1"
          "2606:4700:4700:1111"
        ];
      };
      networks = mkOption {
        type = types.attrsOf (
          types.submodule {
            options.match = mkOption {
              type = types.str;
              description = "The interface name to match";
            };
            options.isRequired = mkOption {
              type = types.bool;
              description = "Require this interface to be connected for network-online.target";
              default = false;
            };
            options.routeMetric = mkOption {
              type = types.nullOr types.int;
              description = "Route metric for DHCPv4 and IPv6 RA (lower is preferred)";
              default = null;
            };
          }
        );
        description = "Network configuration";
        default = {
          default = {
            match = "*";
          };
        };
      };
    };

    username = mkOption {
      type = types.str;
      description = "The linux username";
      default = "nki";
    };
  };

  config = mkIf cfg.enable {
    ## Boot Configuration
    # Set kernel version to latest
    boot.kernelPackages = mkDefault pkgs.linuxPackages_latest;
    # Use the systemd-boot EFI boot loader.
    boot = {
      loader.timeout = 60;
      loader.systemd-boot.enable = true;
      loader.efi.canTouchEfiVariables = true;
      supportedFilesystems.ntfs = true;
    };
    # LUKS devices
    boot.initrd.luks.devices = builtins.mapAttrs (name: path: {
      device = path;
      allowDiscards = true;

      crypttabExtraOpts = [
        "tpm2-device=auto"
        "fido2-device=auto"
      ];
    }) cfg.luksDevices;

    ## Hardware-related

    # Firmware stuff
    services.fwupd.enable = true;

    # Enable sound.
    services.pipewire = {
      enable = true;
      # alsa is optional
      alsa.enable = true;
      alsa.support32Bit = true;

      pulse.enable = true;
    };

    # udev configurations
    services.udev.packages = with pkgs; [
      qmk-udev-rules # For keyboards
    ];
    # udisks
    services.udisks2.enable = true;
    # Bluetooth: just enable
    hardware.bluetooth.enable = true;
    hardware.bluetooth.package = pkgs.bluez5-experimental; # Why do we need experimental...?
    hardware.bluetooth.settings.General.Experimental = true;
    services.blueman.enable = true; # For a GUI
    # Zswap
    boot.kernelParams = [
      "zswap.enabled=1" # enables zswap
      "zswap.compressor=zstd" # compression algorithm
      "zswap.max_pool_percent=20" # maximum percentage of RAM that zswap is allowed to use
      "zswap.shrinker_enabled=1" # whether to shrink the pool proactively on high memory pressure    ];
    ];

    ## Users
    users.users.${cfg.username} = {
      isNormalUser = true;
      uid = 1000;
      extraGroups = [
        "wheel" # Enable ‘sudo’ for the user.
        "plugdev" # Enable openrazer-daemon privileges
        "audio"
        "video"
        "input"
      ];
      shell = pkgs.fish;
    };
    nix.settings.trusted-users = [
      "root"
      cfg.username
    ];

    ## Network configuration
    systemd.network.enable = true;
    networking.dhcpcd.enable = lib.mkForce false;
    networking.useDHCP = false;
    networking.useNetworkd = true;
    systemd.network.wait-online.enable = false;
    networking.hostName = cfg.networking.hostname;
    networking.wireless.iwd.enable = true;
    networking.wireless.iwd.settings = {
      General = {
        EnableNetworkConfiguration = false;
        Country = cfg.networking.country;
        AddressRandomization = "network";
      };
      Rank = {
        BandModifier2_4GHz = "0.5";
        BandModifier5GHz = "0.8";
        BandModifier6GHz = "1";
      };
    };
    systemd.network.networks = builtins.mapAttrs (
      name: cfg:
      {
        matchConfig.Name = cfg.match;
        networkConfig.DHCP = "yes";
        linkConfig.RequiredForOnline = if cfg.isRequired then "yes" else "no";
      }
      // lib.optionalAttrs (cfg.routeMetric != null) {
        dhcpV4Config.RouteMetric = cfg.routeMetric;
        ipv6AcceptRAConfig.RouteMetric = cfg.routeMetric;
      }
    ) cfg.networking.networks;
    # Leave DNS to systemd-resolved
    services.resolved = {
      enable = true;
    }
    // (
      if config.system.nixos.release == "25.11" then
        {
          domains = cfg.networking.dnsServers;
          fallbackDns = cfg.networking.dnsServers;
        }
      else
        {
          settings = {
            Resolve.Domains = cfg.networking.dnsServers;
            Resolve.FallbackDns = cfg.networking.dnsServers;
          };
        }
    );
    # Network namespaces management
    systemd.services."netns@" = {
      description = "Network namespace %I";
      before = [ "network.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.iproute2}/bin/ip netns add %I";
        ExecStop = "${pkgs.iproute2}/bin/ip netns del %I";
      };
    };
    hardware.wirelessRegulatoryDatabase = true;

    ## Time and Region
    time.timeZone = lib.mkDefault "Europe/Zurich";
    # Select internationalisation properties.
    console.keyMap = "jp106"; # Console key layout
    i18n.defaultLocale = "ja_JP.UTF-8";
    # Input methods (only fcitx5 works reliably on Wayland)
    i18n.inputMethod = {
      fcitx5.waylandFrontend = true;
      fcitx5.addons = with pkgs; [
        fcitx5-mozc
        qt6Packages.fcitx5-unikey
        fcitx5-gtk
      ];
    }
    // (
      if config.system.nixos.release == "24.05" then
        {
          enabled = "fcitx5";
        }
      else
        {
          enable = true;
          type = "fcitx5";
        }
    );

    # Default packages
    environment.systemPackages = with pkgs; [
      kakoune # An editor
      wget # A simple fetcher

      ## System monitoring tools
      usbutils # lsusb and friends
      pciutils # lspci and friends
      psmisc # killall, pstree, ...
      lm_sensors # sensors

      ## Security stuff
      libsForQt5.qtkeychain

      ## Wayland
      kdePackages.qtwayland
    ];
    # Add a reliable terminal
    programs.fish.enable = true;
    # programs.gnome-terminal.enable = true;
    # KDEConnect is just based
    programs.kdeconnect.enable = true;
    programs.partition-manager.enable = true;
    # Flatpaks are useful... sometimes...
    services.flatpak.enable = true;
    # AppImages should run
    programs.appimage = {
      enable = true;
      binfmt = true;
    };
    # DConf for GNOME configurations
    programs.dconf.enable = true;
    # Gaming! (not for ARM64)
    programs.steam.enable = true;
    programs.gamescope = {
      enable = true;
      # capSysNice = true; # https://github.com/NixOS/nixpkgs/issues/351516
      args = [
        "--adaptive-sync"
        "--rt"
      ];
    };

    ## Services
    # OpenSSH so you can SSH to me
    services.openssh.enable = true;
    services.openssh.openFirewall = false;
    services.openssh.settings.AcceptEnv = [
      "COLORTERM"
      "TERM_PROGRAM"
      "TERM_PROGRAM_VERSION"
    ];
    # PAM
    security.pam.services.login.enableKwallet = true;
    security.pam.services.lightdm.enableKwallet = true;
    security.pam.services.swaylock = { };
    # Printers
    services.printing.enable = true;
    # Portals
    xdg.portal = {
      enable = true;
      wlr.enable = true;
      xdgOpenUsePortal = true;
      # gtk portal needed to make gtk apps happy
      extraPortals = [
        pkgs.kdePackages.xdg-desktop-portal-kde
        pkgs.xdg-desktop-portal-gtk
      ];

      config.sway.default = [
        "wlr"
        "kde"
        "kwallet"
      ];
      config.niri = {
        default = [
          "kde"
          "gnome"
          "gtk"
        ];
        # "org.freedesktop.impl.portal.Access" = "gtk";
        # "org.freedesktop.impl.portal.Notification" = "gtk";
        "org.freedesktop.impl.portal.ScreenCast" = "gnome";
        "org.freedesktop.impl.portal.Secret" = "kwallet";
        "org.freedesktop.impl.portal.FileChooser" = "kde";
      };
    };
    # D-Bus
    services.dbus.packages = with pkgs; [ gcr_4 ];

    ## Environment
    environment.variables = {
      # Set default editor
      EDITOR = "kak";
      VISUAL = "kak";
    };

    # Trust my own cert
    security.pki.certificateFiles = [ ../../../nki-home/cert.pem ];

    # Disable kded6's gtkconfig module (from kde-gtk-config, which plasma6.nix
    # puts in requiredPackages so excludePackages cannot remove it). Home
    # Manager + DMS manage GTK theming, and when kded6 is D-Bus-activated
    # outside Plasma (e.g. via Dolphin/Okular), gtkconfig conflicts with Home
    # Manager's read-only gtk-3.0/settings.ini symlink, causing GTK3 to unload
    # libcolorreload-gtk-module.so with an active GFileMonitor on colors.css
    # and segfaulting all running GTK3 apps simultaneously.
    environment.etc."xdg/kded6rc".text = ''
      [Module-gtkconfig][$i]
      autoload=false
    '';

    systemd.user.services.orca.wantedBy = lib.mkForce [ ]; # Temp fix for https://github.com/NixOS/nixpkgs/issues/462935
  };
}
