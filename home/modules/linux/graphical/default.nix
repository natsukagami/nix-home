{
  pkgs,
  lib,
  config,
  osConfig ? { },
  ...
}:
with lib;
let
  cfg = config.linux.graphical;

  vscode = with pkgs; unstable.vscode-fhs;

  wifi-indicator = pkgs.writeScriptBin "wifi-indicator" ''
    #!/usr/bin/env fish

    set wifi_output (${lib.getExe pkgs.iw} wlan0 link | rg "SSID: (.+)" --replace '🛜 $1' | string trim)

    if test -z $wifi_output
      echo "❌ not connected"
    else
      echo $wifi_output
    end
  '';

  mkPackageWithDesktopOption =
    opts:
    mkOption (
      {
        type = types.submodule {
          options = {
            package = mkOption {
              type = types.package;
              description = "The package for " + description;
            };
            desktopFile = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "The desktop file name for " + description + ", defaults to [packagename].desktop";
            };
          };
        };
      }
      // opts
    );

  desktopFileOf =
    cfg:
    if cfg.desktopFile == null then
      "${cfg.package}/share/applications/${cfg.package.pname}.desktop"
    else
      cfg.desktopFile;
in
{
  imports = [
    ./x11.nix
    ./wayland.nix
    ./alacritty.nix
  ];
  options.linux.graphical = {
    type = mkOption {
      type = types.nullOr (
        types.enum [
          "x11"
          "wayland"
        ]
      );
      description = "Enable linux graphical configurations, with either 'x11' or 'wayland'";
      default = null;
    };
    wallpaper = mkOption {
      type = types.oneOf [
        types.str
        types.path
      ];
      description = "Path to the wallpaper file";
      default = "";
    };
    startup = mkOption {
      type = types.listOf types.package;
      description = "List of packages to include in ~/.config/autostart";
      default = [
        cfg.defaults.webBrowser.package
        pkgs.thunderbird-bin
        cfg.defaults.discord.package
      ];
    };
    defaults = {
      webBrowser = mkPackageWithDesktopOption { description = "default web browser"; };
      terminal = mkPackageWithDesktopOption {
        description = "default terminal";
        default.package = config.programs.ghostty.package;
      };
      discord = mkPackageWithDesktopOption {
        description = "Discord client";
        default.package = pkgs.discord-canary;
      };
    };
  };
  config = mkIf (cfg.type != null) {
    # Packages
    home.packages = (
      with pkgs;
      [
        cfg.defaults.webBrowser.package
        cfg.defaults.terminal.package

        ## GUI stuff
        evince # PDF reader
        gparted
        vscode
        kdePackages.gwenview # For images?
        deluge # Torrent client
        pavucontrol # PulseAudio control panel
        # cinny-desktop
        gajim
        # Audio
        qpwgraph # Pipewire graph
        audacity
        vlc
        spotify
        limusic

        # unstable.zotero
        libreoffice

        mpv
        haruna
        anki-bin

        # Chat stuff
        # telegram-desktop
        karere
        slack
        zoom-us

        # Gaming stuff
        # lutris
        glycin-loaders
        umu-launcher

        ## CLI stuff
        dex # .desktop file management, startup
        # sct # Display color temperature
        xdg-utils # Open stuff
        wifi-indicator
      ]
      ++ cfg.startup
    );

    # OBS
    programs.obs-studio = {
      enable = true;
      plugins = with pkgs.obs-studio-plugins; [
        wlrobs
        input-overlay
        obs-pipewire-audio-capture
      ];
    };

    home.sessionVariables = {
      # Increase AMD's shader cache size to 50GB
      MESA_SHADER_CACHE_MAX_SIZE = "50GB";
    };

    # Cursor
    home.pointerCursor = {
      enable = true;
      package = pkgs.suwako-cursors;
      gtk.enable = true;
      name = "Suwako";
      size = 32;
    };

    # MIME set ups
    xdg.enable = true;
    xdg.mimeApps.enable = true;

    xdg.mimeApps.associations.added = {
      "x-scheme-handler/mailto" = [
        "thunderbird.desktop"
        "org.gnome.Evolution.desktop"
      ];
      "application/pdf" = [ "org.gnome.Evince.desktop" ];
      "text/plain" = [ "kakoune.desktop" ];

      # Other Thunderbird stuff
      "x-scheme-handler/mid" = [ "thunderbird.desktop" ];
      "x-scheme-handler/news" = [ "thunderbird.desktop" ];
      "x-scheme-handler/snews" = [ "thunderbird.desktop" ];
      "x-scheme-handler/nntp" = [ "thunderbird.desktop" ];
      "x-scheme-handler/feed" = [ "thunderbird.desktop" ];
      "application/rss+xml" = [ "thunderbird.desktop" ];
      "application/x-extension-rss" = [ "thunderbird.desktop" ];
      "x-scheme-handler/tg2" = [ "org.telegram.desktop.desktop" ];
      "x-scheme-handler/tonsite2" = [ "org.telegram.desktop.desktop" ];

      # Other browser stuff
      "application/x-extension-htm" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "application/x-extension-html" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "application/x-extension-shtml" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "application/xhtml+xml" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "application/x-extension-xhtml" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "application/x-extension-xht" = [ (desktopFileOf cfg.defaults.webBrowser) ];

      "image/avif" = "org.kde.gwenview.desktop";
      "image/bmp" = "org.kde.gwenview.desktop";
      "image/gif" = "org.kde.gwenview.desktop";
      "image/jpeg" = "org.kde.gwenview.desktop";
      "image/png" = "org.kde.gwenview.desktop";
      "image/svg+xml" = "org.kde.gwenview.desktop";
      "image/webp" = "org.kde.gwenview.desktop";
    };
    xdg.mimeApps.defaultApplications = {
      # Email
      "x-scheme-handler/mailto" = [
        "thunderbird.desktop"
        "org.gnome.Evolution.desktop"
      ];
      "x-scheme-handler/webcal" = [ "thunderbird.desktop" ];
      "x-scheme-handler/webcals" = [ "thunderbird.desktop" ];

      # Other Thunderbird stuff
      "x-scheme-handler/mid" = [ "thunderbird.desktop" ];
      "x-scheme-handler/news" = [ "thunderbird.desktop" ];
      "x-scheme-handler/snews" = [ "thunderbird.desktop" ];
      "x-scheme-handler/nntp" = [ "thunderbird.desktop" ];
      "x-scheme-handler/feed" = [ "thunderbird.desktop" ];
      "application/rss+xml" = [ "thunderbird.desktop" ];
      "application/x-extension-rss" = [ "thunderbird.desktop" ];

      # Default web browser stuff
      "text/html" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "x-scheme-handler/chrome" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "x-scheme-handler/about" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "x-scheme-handler/unknown" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "x-scheme-handler/http" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "x-scheme-handler/https" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "x-scheme-handler/ftp" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "x-scheme-handler/ftps" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "x-scheme-handler/file" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "application/x-extension-htm" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "application/x-extension-html" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "application/x-extension-shtml" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "application/xhtml+xml" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "application/x-extension-xhtml" = [ (desktopFileOf cfg.defaults.webBrowser) ];
      "application/x-extension-xht" = [ (desktopFileOf cfg.defaults.webBrowser) ];

      # Torrent
      "application/x-bittorrent" = [ "deluge.desktop" ];
      "x-scheme-handler/magnet" = [ "deluge.desktop" ];

      # Text
      "text/plain" = [ "kakoune.desktop" ];
      "application/pdf" = [ "okularApplication_pdf.desktop" ];

      # Files
      "inode/directory" = [ "org.kde.dolphin.desktop" ];

      # Telegram
      "x-scheme-handler/tg2" = "org.telegram.desktop.desktop";
      "x-scheme-handler/tonsite2" = "org.telegram.desktop.desktop";

      # Discord
      "x-scheme-handler/discord" = [ (desktopFileOf cfg.defaults.discord) ];

      # Images
      "image/avif" = "org.kde.gwenview.desktop";
      "image/bmp" = "org.kde.gwenview.desktop";
      "image/gif" = "org.kde.gwenview.desktop";
      "image/jpeg" = "org.kde.gwenview.desktop";
      "image/png" = "org.kde.gwenview.desktop";
      "image/svg+xml" = "org.kde.gwenview.desktop";
      "image/webp" = "org.kde.gwenview.desktop";
    };

    # Add one for kakoune
    xdg.desktopEntries."kakoune" = {
      name = "Kakoune";
      genericName = "Text Editor";
      exec = "${lib.getExe pkgs.kitty} --class kitty-float -o initial_window_width=150c -o initial_window_height=40c ${pkgs.writeShellScript "editor.sh" ''
        $EDITOR "$@"
      ''} %U";
      # exec = "kakoune %U";
      terminal = false;
      mimeType = [ "text/plain" ];
    };

    # Theming
    ## GTK
    gtk.enable = true;
    gtk.cursorTheme = { inherit (config.home.pointerCursor) package name size; };
    gtk.font.name = "IBM Plex Sans JP";
    gtk.font.size = 10;
    gtk.iconTheme = {
      package = pkgs.kdePackages.breeze-icons;
      name = "breeze";
    };
    # gtk.theme = {
    #   package = pkgs.kdePackages.breeze-gtk;
    #   name = "Breeze";
    # };
    gtk.gtk2.configLocation = "${config.xdg.configHome}/gtk-2.0/gtkrc";
    gtk.gtk2.extraConfig = ''
      gtk-enable-animations=1
      gtk-im-module="fcitx"
      gtk-theme-name="Numix"
      gtk-primary-button-warps-slider=1
      gtk-toolbar-style=3
      gtk-menu-images=1
      gtk-button-images=1
      gtk-sound-theme-name="ocean"
      gtk-icon-theme-name="breeze"
    '';
    gtk.gtk3.extraConfig = {
      gtk-im-module = "fcitx";
    }
    // lib.optionalAttrs (osConfig.services.desktopManager.plasma6.enable or false) {
      gtk-modules = "colorreload-gtk-module";
    };
    gtk.gtk4.extraConfig.gtk-im-module = "fcitx";
    ## Qt
    qt.enable = true;
    qt.platformTheme.name = "kde";
    qt.platformTheme.package = with pkgs.kdePackages; [
      plasma-integration
      systemsettings
    ];
    qt.style.package = [ pkgs.kdePackages.breeze ];
    qt.style.name = "Breeze";

    xdg.configFile =
      let
        f = pkg: {
          name = "autostart/${pkg.name}.desktop";
          value = {
            source =
              let
                srcFile = pkgs.runCommand "${pkg.name}-startup" { } ''
                  mkdir -p $out
                  cp $(ls -d ${pkg}/share/applications/*.desktop | head -n 1) $out/${pkg.name}.desktop
                '';
              in
              "${srcFile}/${pkg.name}.desktop";
          };
        };
        autoStartup = listToAttrs (map f cfg.startup);
      in
      autoStartup;
    # IBus configuration
    # dconf.settings."desktop/ibus/general" = {
    #   engines-order = hm.gvariant.mkArray hm.gvariant.type.string [ "xkb:jp::jpn" "mozc-jp" "Bamboo" ];
    #   reload-engines = hm.gvariant.mkArray hm.gvariant.type.string [ "xkb:jp::jpn" "mozc-jp" "Bamboo" ];
    # };
    # dconf.settings."desktop/ibus/general/hotkey" = {
    #   triggers = hm.gvariant.mkArray hm.gvariant.type.string [ "<Super>z" ];
    # };

    # Some graphical targets
    systemd.user.targets = {
      # For system trays, usually after graphical-session
      tray = {
        Unit.Description = lib.mkDefault "System tray";
        Unit.Requires = [ "graphical-session-pre.target" ];
        Unit.Before = [ "xdg-desktop-autostart.target" ];
        Unit.PartOf = [ "graphical-session.target" ];
        Install.WantedBy = [ "graphical-session.target" ];
      };
      # XWayland target
      xwayland = {
        Unit.Description = "XWayland support";
        Unit.Requires = [ "graphical-session-pre.target" ];
        Unit.PartOf = [ "graphical-session.target" ];
        Unit.Before = [ "xdg-desktop-autostart.target" ];
        Install.WantedBy = [ "graphical-session.target" ];
      };
    };
  };
}
