{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.nix-build-farm;
  powerCfg = cfg.powerSaver;
  hosts = import ./hosts.nix;
  isBuilder = host: host ? "builder";
  hostIsBuilder = cfg.enable && (isBuilder hosts.${cfg.hostname});

  stateDir = "/var/lib/nix-build-farm";
  builderDisabledFile = "${stateDir}/builder-disabled";
  powerSaverSavedFile = "${stateDir}/power-saver-saved-builder";
  lockFile = "${stateDir}/.lock";

  escapeFishArg = s: "'${lib.replaceStrings [ "\\" "'" ] [ "\\\\" "\\'" ] s}'";

  watcherScript = pkgs.writeFishApplication {
    name = "nix-build-farm-power-saver";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.glib
      pkgs.power-profiles-daemon
      pkgs.util-linux
    ];
    text = ''
      # Event-driven watcher that pauses incoming Nix remote builds when
      # power-profiles-daemon switches to the "power-saver" profile.
      #
      # State transitions (serialized via /var/lib/nix-build-farm/.lock):
      #   - Entering power-saver: records the prior builder state (on/off) in
      #     power-saver-saved-builder (if not already recorded) and creates
      #     builder-disabled so nix-build-farm-ssh-gate rejects new builds.
      #   - Leaving power-saver: restores builder-disabled according to
      #     power-saver-saved-builder and removes the saved-state file. If the
      #     user manually ran `nix-build-farm builder ...`, the saved-state file
      #     was cleared and the manual choice is preserved.

      set -g state_dir ${escapeFishArg stateDir}
      set -g builder_disabled ${escapeFishArg builderDisabledFile}
      set -g power_saver_saved ${escapeFishArg powerSaverSavedFile}
      set -g lock_file ${escapeFishArg lockFile}
      set -g last_mode ""

      # Atomically create a 0644 marker file at target (caller must hold lock_file).
      function touch_flag_locked --argument-names target --description "Atomically create a marker file"
          set -l tmp "$state_dir/.flag.tmp"
          rm -f "$tmp"; or return 1
          printf "" >"$tmp"; or return 1
          chmod 0644 "$tmp"; or return 1
          mv -Tf "$tmp" "$target"; or return 1
      end

      # Query the active power profile and apply the corresponding builder state.
      function apply_profile --description "Reconcile builder state with active power profile"
          set -l profile (powerprofilesctl get 2>/dev/null)
          if test -z "$profile"
              return 0
          end

          set -l mode normal
          if test "$profile" = power-saver
              set mode power-saver
          end

          if test "$mode" = "$last_mode"
              return 0
          end
          set -g last_mode "$mode"

          mkdir -p "$state_dir"; or return 1
          chmod 0755 "$state_dir"; or return 1

          begin
              flock 9; or return 1
              if test "$mode" = power-saver
                  if not test -e "$power_saver_saved"
                      set -l prev on
                      if test -e "$builder_disabled"
                          set prev off
                      end
                      set -l tmp "$state_dir/.power-saver-saved.tmp"
                      printf '%s\n' "$prev" >"$tmp"; or return 1
                      chmod 0644 "$tmp"; or return 1
                      mv -Tf "$tmp" "$power_saver_saved"; or return 1
                      touch_flag_locked "$builder_disabled"; or return 1
                      echo "Switched to power-saver: disabled Nix remote builder (saved previous state: $prev)"
                  else
                      touch_flag_locked "$builder_disabled"; or return 1
                      set -l prev (string trim -- (cat "$power_saver_saved" 2>/dev/null))
                      echo "In power-saver: keeping Nix remote builder disabled (saved state: $prev)"
                  end
              else
                  if test -e "$power_saver_saved"
                      set -l prev (string trim -- (cat "$power_saver_saved" 2>/dev/null))
                      if test "$prev" = on
                          rm -f "$builder_disabled"; or return 1
                          echo "Left power-saver ($profile): restored Nix remote builder to on"
                      else
                          touch_flag_locked "$builder_disabled"; or return 1
                          echo "Left power-saver ($profile): kept Nix remote builder off"
                      end
                      rm -f "$power_saver_saved"; or return 1
                  end
              end
          end 9>"$lock_file"
      end

      # Wait briefly for power-profiles-daemon to become available on boot.
      for _ in (seq 1 20)
          if powerprofilesctl get >/dev/null 2>&1
              break
          end
          sleep 0.5
      end

      # Apply the current profile immediately before waiting for D-Bus events.
      apply_profile

      # Listen for power-profiles-daemon changes over system D-Bus (event-driven, no polling).
      # Also re-apply if the bus name changes owner (e.g., after a daemon restart).
      stdbuf -oL gdbus monitor \
          --system \
          --dest org.freedesktop.UPower.PowerProfiles \
          --object-path /org/freedesktop/UPower/PowerProfiles \
      | while read -l line
          if string match -q -- "*'ActiveProfile':*" "$line"; or string match -q -- '*is owned by*' "$line"
              apply_profile
          end
      end

      # Exit non-zero if gdbus monitor terminates unexpectedly so systemd restarts the service.
      exit 1
    '';
  };
in
{
  options.services.nix-build-farm.powerSaver = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = hostIsBuilder && (config.services.power-profiles-daemon.enable or false);
      defaultText = lib.literalExpression ''
        config.services.nix-build-farm.enable
        && (host is a builder)
        && (config.services.power-profiles-daemon.enable or false)
      '';
      description = "Automatically disable remote Nix building as a builder on the power-saver profile and restore the previous value when leaving it";
    };
  };

  config = lib.mkIf (cfg.enable && powerCfg.enable && hostIsBuilder) {
    systemd.services.nix-build-farm-power-saver = {
      description = "Disable Nix remote builder on power-saver power profile";
      after = [
        "dbus.service"
        "power-profiles-daemon.service"
        "nix-build-farm-init.service"
      ];
      wants = [ "power-profiles-daemon.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "simple";
        ExecStart = lib.getExe watcherScript;
        Restart = "on-failure";
        RestartSec = 3;
      };
    };
  };
}
