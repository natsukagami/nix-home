{
  config,
  osConfig ? { },
  lib,
  pkgs,
  ...
}:
let
  niriCfg = config.programs.my-niri;
  cfg = niriCfg.powerSaver;

  escapeFishArg = s: "'${lib.replaceStrings [ "\\" "'" ] [ "\\\\" "\\'" ] s}'";

  niriPowerSaverFile = pkgs.writeText "niri-power-saver.kdl" ''
    window-rule {
        background-effect {
            blur true
            xray true
        }
    }

    window-rule {
        match app-id=r#"^com\.mitchellh\.ghostty$"#
        background-effect {
            blur false
        }
    }

    animations {
        off
    }
  '';

  ghosttyPowerSaverFile = pkgs.writeText "ghostty-power-saver.conf" ''
    background-opacity = 1.0
    background-blur = false
  '';

  applyPowerSaverModes = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      name: out:
      "        niri msg output ${escapeFishArg name} mode ${escapeFishArg out.mode} >/dev/null 2>&1"
    ) cfg.outputs
  );

  applyNormalModes = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      name: out:
      "        niri msg output ${escapeFishArg name} mode ${escapeFishArg out.normalMode} >/dev/null 2>&1"
    ) cfg.outputs
  );

  niriPackage = osConfig.programs.niri.package or pkgs.niri;

  runtimeInputs = [
    pkgs.coreutils
    pkgs.glib
    pkgs.power-profiles-daemon
    niriPackage
  ];

  runtimePath = lib.concatMapStringsSep " " (p: escapeFishArg "${lib.getBin p}/bin") runtimeInputs;

  watcherScript = pkgs.writeTextFile {
    name = "niri-power-saver";
    executable = true;
    destination = "/bin/niri-power-saver";
    meta.mainProgram = "niri-power-saver";
    checkPhase = ''
      HOME="$TMPDIR" ${lib.getExe pkgs.fish} --no-config --no-execute "$target"
    '';
    text = ''
      #!${lib.getExe pkgs.fish} --no-config

      set -gx PATH ${runtimePath} $PATH

      set -l config_home "$HOME/.config"
      if set -q XDG_CONFIG_HOME; and test -n "$XDG_CONFIG_HOME"
          set config_home "$XDG_CONFIG_HOME"
      end

      set -g niri_dir "$config_home/niri/dms"
      set -g niri_file "$niri_dir/power-saver.kdl"
      set -g ghostty_dir "$config_home/ghostty"
      set -g ghostty_file "$ghostty_dir/power-saver.conf"
      set -g last_mode ""

      mkdir -p "$niri_dir" "$ghostty_dir"

      function write_from_file --argument-names target src
          set -l tmp (mktemp "$target.XXXXXX")
          if test -n "$src"
              cat "$src" > "$tmp"
          end
          mv -f "$tmp" "$target"
      end

      function reload_ghostty
          if gdbus call \
              --session \
              --dest org.freedesktop.DBus \
              --object-path /org/freedesktop/DBus \
              --method org.freedesktop.DBus.NameHasOwner \
              com.mitchellh.ghostty 2>/dev/null | string match -q '*true*'
              gdbus call \
                  --session \
                  --dest com.mitchellh.ghostty \
                  --object-path /com/mitchellh/ghostty \
                  --method org.gtk.Actions.Activate \
                  reload-config "@av []" "@a{sv} {}" >/dev/null 2>&1
          end
      end

      function apply_profile
          set -l profile (powerprofilesctl get 2>/dev/null)
          if test -z "$profile"
              set profile balanced
          end

          set -l mode normal
          if test "$profile" = power-saver
              set mode power-saver
          end

          if test "$mode" = "$last_mode"
              return 0
          end
          set -g last_mode "$mode"

          if test "$mode" = power-saver
              write_from_file "$niri_file" ${escapeFishArg "${niriPowerSaverFile}"}
              write_from_file "$ghostty_file" ${escapeFishArg "${ghosttyPowerSaverFile}"}
              niri msg action load-config-file >/dev/null 2>&1
      ${applyPowerSaverModes}
          else
              write_from_file "$niri_file" ""
              write_from_file "$ghostty_file" ""
              niri msg action load-config-file >/dev/null 2>&1
      ${applyNormalModes}
          end

          reload_ghostty
      end

      # Wait briefly for Niri's IPC socket to come up on login
      for i in 1 2 3 4 5
          if niri msg outputs >/dev/null 2>&1
              break
          end
          sleep 0.5
      end

      apply_profile

      # Listen for power-profiles-daemon changes over system D-Bus (event-driven, no polling)
      stdbuf -oL gdbus monitor \
          --system \
          --dest org.freedesktop.UPower.PowerProfiles \
          --object-path /org/freedesktop/UPower/PowerProfiles \
      | while read -l line
          if string match -q '*ActiveProfile*' -- "$line"
              apply_profile
          end
      end
    '';
  };
in
{
  options.programs.my-niri.powerSaver = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = niriCfg.enableLaptop && (osConfig.services.power-profiles-daemon.enable or false);
      description = "Automatically apply power-saving Niri and Ghostty overrides on the power-saver profile";
    };

    outputs = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            mode = lib.mkOption {
              type = lib.types.str;
              description = "Display mode to apply in power-saver profile (e.g. 2880x1920@60.000)";
            };
            normalMode = lib.mkOption {
              type = lib.types.str;
              default = "auto";
              description = "Display mode to restore when leaving power-saver profile (e.g. 2880x1920@120.000 or auto)";
            };
          };
        }
      );
      default = { };
      description = "Per-output mode overrides applied via niri msg output on power-saver profile changes";
    };
  };

  config = lib.mkIf (niriCfg.enable && cfg.enable) {
    home.activation.ensureNiriPowerSaverFiles = lib.hm.dag.entryBefore [ "linkGeneration" ] ''
      run mkdir -p "${config.xdg.configHome}/niri/dms" "${config.xdg.configHome}/ghostty"
      run touch "${config.xdg.configHome}/niri/dms/power-saver.kdl"
      run touch "${config.xdg.configHome}/ghostty/power-saver.conf"
    '';

    systemd.user.services.niri-power-saver = {
      Unit = {
        Description = "Sync Niri and Ghostty power-saving overrides with power-profiles-daemon";
        After = [ "niri.service" ];
        PartOf = [ "niri.service" ];
      };
      Service = {
        ExecStart = lib.getExe watcherScript;
        Restart = "on-failure";
        RestartSec = 3;
      };
      Install = {
        WantedBy = [ "niri.service" ];
      };
    };
  };
}
