{
  config,
  lib,
  pkgs,
  ...
}:
with { inherit (lib) mkOption types mkIf; };
let
  cfg = config.services.nix-build-farm;
  hosts = import ./hosts.nix;

  build-user = "nix-builder";

  isBuilder = host: host ? "builder";
  allBuilders = lib.filterAttrs (_: isBuilder) hosts;

  stateDir = "/var/lib/nix-build-farm";
  machinesLink = "${stateDir}/machines";
  hostDisabledFile = "${stateDir}/host-disabled";
  builderDisabledFile = "${stateDir}/builder-disabled";
  powerSaverSavedFile = "${stateDir}/power-saver-saved-builder";
  lockFile = "${stateDir}/.lock";

  escapeFishArg = s: "'${lib.replaceStrings [ "\\" "'" ] [ "\\\\" "\\'" ] s}'";
in
{
  imports = [ ./power-saver.nix ];

  options.services.nix-build-farm = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to enable nix-build-farm as a client";
    };
    hostname = mkOption {
      type = types.enum (builtins.attrNames hosts);
      description = "The hostname as listed in ./hosts.nix file";
    };
    privateKeyFile = mkOption {
      type = types.path;
      description = "The path to the private SSH key file";
    };

    ipAddrs = mkOption {
      type = types.str;
      description = "The ip addresses to limit access to";
      default = "11.0.0.*";
    };
  };

  config = mkIf cfg.enable (
    let
      host = hosts.${cfg.hostname};
      hostIsBuilder = isBuilder host;
      otherHosts = lib.filterAttrs (name: _: name != cfg.hostname) hosts;
      otherBuilders = lib.filterAttrs (name: _: name != cfg.hostname) allBuilders;

      syncMachines = pkgs.writeFishApplication {
        name = "nix-build-farm-sync-machines";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.util-linux
        ];
        text = ''
          # Synchronize /var/lib/nix-build-farm/machines with the current host state.
          #
          # Run during NixOS activation and by nix-build-farm-init.service before
          # nix-daemon starts. When remote offloading is enabled and /etc/nix/machines
          # exists, atomically symlinks machines -> /etc/nix/machines; otherwise
          # atomically replaces it with an empty file so Nix builds locally only.

          set -l state_dir ${escapeFishArg stateDir}
          set -l machines_link ${escapeFishArg machinesLink}
          set -l host_disabled ${escapeFishArg hostDisabledFile}
          set -l lock_file ${escapeFishArg lockFile}
          set -l tmp "$state_dir/.machines.tmp"

          mkdir -p "$state_dir"; or exit 1
          chmod 0755 "$state_dir"; or exit 1

          begin
              flock 9; or exit 1
              rm -f "$tmp"; or exit 1
              if test -e "$host_disabled"; or not test -e /etc/nix/machines
                  printf "" >"$tmp"; or exit 1
                  chmod 0644 "$tmp"; or exit 1
              else
                  ln -s /etc/nix/machines "$tmp"; or exit 1
              end
              mv -Tf "$tmp" "$machines_link"; or exit 1
          end 9>"$lock_file"
        '';
      };

      builderGate = pkgs.writeFishApplication {
        name = "nix-build-farm-ssh-gate";
        text = ''
          # SSH forced-command gate for incoming nix-build-farm remote builds.
          #
          # Referenced via `command="..."` in nix-builder's authorized_keys. Rejects
          # incoming SSH build sessions (including over reused ControlMaster
          # connections) whenever builder mode is disabled, and disallows interactive
          # logins. Leaves PATH untouched and hands SSH_ORIGINAL_COMMAND to bash to
          # preserve the POSIX sh semantics expected by Nix's SSH store protocol.

          set -l builder_disabled ${escapeFishArg builderDisabledFile}
          set -l hostname_label ${escapeFishArg cfg.hostname}

          if test -e "$builder_disabled"
              echo "nix-build-farm: remote building is disabled on $hostname_label" >&2
              exit 1
          end

          if not set -q SSH_ORIGINAL_COMMAND; or test -z "$SSH_ORIGINAL_COMMAND"
              echo "nix-build-farm: interactive shell is not permitted" >&2
              exit 1
          end

          exec ${lib.getExe pkgs.bash} -c "$SSH_ORIGINAL_COMMAND"
        '';
      };

      cli = pkgs.writeFishApplication {
        name = "nix-build-farm";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.util-linux
        ];
        text = ''
          # CLI to inspect and toggle Nix remote building roles on this machine.
          #
          # Roles:
          #   host     Controls whether local Nix builds offload to remote builders
          #            by swapping /var/lib/nix-build-farm/machines between a symlink
          #            to /etc/nix/machines and an empty file (read dynamically by
          #            Nix via `builders = @/var/lib/nix-build-farm/machines`).
          #   builder  Controls whether incoming SSH builds for nix-builder are
          #            accepted by creating/removing builder-disabled, which is
          #            checked by nix-build-farm-ssh-gate on every SSH session.
          #   all      Operates on both roles together.
          #
          # Concurrency & power-saver interaction:
          #   All state mutations serialize on /var/lib/nix-build-farm/.lock via flock.
          #   Manual builder changes remove power-saver-saved-builder so explicit user
          #   overrides are not reverted when leaving the power-saver power profile.

          set -g state_dir ${escapeFishArg stateDir}
          set -g machines_link ${escapeFishArg machinesLink}
          set -g host_disabled ${escapeFishArg hostDisabledFile}
          set -g builder_disabled ${escapeFishArg builderDisabledFile}
          set -g power_saver_saved ${escapeFishArg powerSaverSavedFile}
          set -g lock_file ${escapeFishArg lockFile}
          set -g is_builder ${escapeFishArg (lib.boolToString hostIsBuilder)}
          set -g hostname_label ${escapeFishArg cfg.hostname}

          # Print CLI usage, roles, aliases, and actions.
          function usage --description "Show CLI usage help"
              printf '%s\n' \
                  'Usage:' \
                  '  nix-build-farm [status]' \
                  '  nix-build-farm <on|off|toggle>' \
                  '  nix-build-farm <builder|host|all> [status|on|off|toggle]' \
                  "" \
                  'Roles:' \
                  '  host      Offloading local builds to remote builders (aliases: build-host, client)' \
                  '  builder   Accepting incoming remote builds via SSH (alias: server)' \
                  '  all       Both roles (alias: both; default when role is omitted)' \
                  "" \
                  'Actions:' \
                  '  status    Show current state (default)' \
                  '  on        Enable remote building (alias: enable)' \
                  '  off       Disable remote building (alias: disable)' \
                  '  toggle    Toggle state (for "all": turns off if any role is on, else turns on)'
          end

          # Map a user-supplied role or alias to its canonical name (builder|host|all).
          function normalize_role --argument-names input --description "Normalize a role name or alias"
              switch "$input"
                  case builder server
                      echo builder
                  case host build-host client
                      echo host
                  case all both
                      echo all
                  case '*'
                      return 1
              end
          end

          # Map a user-supplied action or alias to its canonical name (status|on|off|toggle).
          function normalize_action --argument-names input --description "Normalize an action name or alias"
              switch "$input"
                  case status
                      echo status
                  case on enable
                      echo on
                  case off disable
                      echo off
                  case toggle
                      echo toggle
                  case '*'
                      return 1
              end
          end

          # Return 0 when offloading local builds to remote builders is enabled.
          function host_is_on --description "Check whether the host role is enabled"
              not test -e "$host_disabled"
          end

          # Return 0 when this machine is a configured builder and accepting builds.
          function builder_is_on --description "Check whether the builder role is enabled"
              test "$is_builder" = true; and not test -e "$builder_disabled"
          end

          # Print the current status of the build-host (client) role.
          function print_host_status --description "Display host role status"
              if host_is_on
                  echo "host:    on  (offloading to remote builders)"
              else
                  echo "host:    off (local builds only)"
              end
          end

          # Print the current status of the builder (server) role.
          function print_builder_status --description "Display builder role status"
              if test "$is_builder" != true
                  echo "builder: n/a (not configured as a builder on $hostname_label)"
                  return 0
              end

              if builder_is_on
                  echo "builder: on  (accepting remote builds)"
                  return 0
              end

              set -l saved ""
              if test -e "$power_saver_saved"
                  set saved (string trim -- (cat "$power_saver_saved" 2>/dev/null))
              end

              if test "$saved" = on
                  echo "builder: off (paused by power-saver; will restore to on)"
              else
                  echo "builder: off (refusing remote builds)"
              end
          end

          # Print status for the requested canonical role (host|builder|all).
          function print_status --argument-names target_role --description "Display status for a role"
              switch "$target_role"
                  case host
                      print_host_status
                  case builder
                      print_builder_status
                  case all
                      print_host_status
                      print_builder_status
              end
          end

          # Atomically create a 0644 marker file at target (caller must hold lock_file).
          function touch_flag_locked --argument-names target --description "Atomically create a marker file"
              set -l tmp "$state_dir/.flag.tmp"
              rm -f "$tmp"; or return 1
              printf "" >"$tmp"; or return 1
              chmod 0644 "$tmp"; or return 1
              mv -Tf "$tmp" "$target"; or return 1
          end

          # Atomically update machines_link based on host_disabled (caller must hold lock_file).
          function sync_machines_locked --description "Sync machines link with host state"
              set -l tmp "$state_dir/.machines.tmp"
              rm -f "$tmp"; or return 1
              if test -e "$host_disabled"; or not test -e /etc/nix/machines
                  printf "" >"$tmp"; or return 1
                  chmod 0644 "$tmp"; or return 1
              else
                  ln -s /etc/nix/machines "$tmp"; or return 1
              end
              mv -Tf "$tmp" "$machines_link"; or return 1
          end

          # Enable or disable the host role and update machines_link (caller must hold lock_file).
          function set_host_locked --argument-names desired --description "Set host role to on or off"
              if test "$desired" = on
                  rm -f "$host_disabled"; or return 1
              else
                  touch_flag_locked "$host_disabled"; or return 1
              end
              sync_machines_locked; or return 1
          end

          # Enable or disable the builder role and clear any pending power-saver restore
          # (caller must hold lock_file).
          function set_builder_locked --argument-names desired --description "Set builder role to on or off"
              if test "$is_builder" != true
                  return 0
              end
              if test "$desired" = on
                  rm -f "$builder_disabled"; or return 1
              else
                  touch_flag_locked "$builder_disabled"; or return 1
              end
              # Manual builder changes supersede any pending power-saver restore.
              rm -f "$power_saver_saved"; or return 1
          end

          # Parse positional arguments into canonical role and action.
          set -l role all
          set -l action status
          set -l normalized ""

          switch (count $argv)
              case 0
                  # Defaults (all, status) apply.
              case 1
                  switch "$argv[1]"
                      case -h --help help
                          usage
                          exit 0
                      case '*'
                          if set normalized (normalize_action "$argv[1]")
                              set role all
                              set action "$normalized"
                          else if set normalized (normalize_role "$argv[1]")
                              set role "$normalized"
                              set action status
                          else
                              echo "nix-build-farm: unknown argument: $argv[1]" >&2
                              usage >&2
                              exit 2
                          end
                  end
              case 2
                  if not set role (normalize_role "$argv[1]")
                      echo "nix-build-farm: unknown role: $argv[1]" >&2
                      usage >&2
                      exit 2
                  end
                  if not set action (normalize_action "$argv[2]")
                      echo "nix-build-farm: unknown action: $argv[2]" >&2
                      usage >&2
                      exit 2
                  end
              case '*'
                  echo "nix-build-farm: too many arguments" >&2
                  usage >&2
                  exit 2
          end

          # Status queries are read-only and do not require root.
          if test "$action" = status
              print_status "$role"
              exit 0
          end

          # Reject explicit builder mutations on machines not configured as builders.
          if test "$role" = builder; and test "$is_builder" != true
              echo "nix-build-farm: this machine ($hostname_label) is not configured as a builder" >&2
              exit 1
          end

          # State files under /var/lib/nix-build-farm are root-owned.
          set -l uid (id -u); or exit 1
          if test "$uid" -ne 0
              echo "nix-build-farm: root privileges are required (run with sudo)" >&2
              exit 1
          end

          mkdir -p "$state_dir"; or exit 1
          chmod 0755 "$state_dir"; or exit 1

          # Apply the requested state transition while holding the exclusive lock.
          begin
              flock 9; or exit 1
              switch "$role:$action"
                  case host:on
                      set_host_locked on; or exit 1
                  case host:off
                      set_host_locked off; or exit 1
                  case host:toggle
                      if host_is_on
                          set_host_locked off; or exit 1
                      else
                          set_host_locked on; or exit 1
                      end
                  case builder:on
                      set_builder_locked on; or exit 1
                  case builder:off
                      set_builder_locked off; or exit 1
                  case builder:toggle
                      if builder_is_on
                          set_builder_locked off; or exit 1
                      else
                          set_builder_locked on; or exit 1
                      end
                  case all:on
                      set_host_locked on; or exit 1
                      set_builder_locked on; or exit 1
                  case all:off
                      set_host_locked off; or exit 1
                      set_builder_locked off; or exit 1
                  case all:toggle
                      if host_is_on; or builder_is_on
                          set_host_locked off; or exit 1
                          set_builder_locked off; or exit 1
                      else
                          set_host_locked on; or exit 1
                          set_builder_locked on; or exit 1
                      end
              end
          end 9>"$lock_file"

          print_status "$role"
        '';
      };
    in
    {
      nix.distributedBuilds = true;
      nix.buildMachines = lib.mapAttrsToList (
        name: host:
        {
          hostName = host.host;
          sshUser = build-user;
          sshKey = cfg.privateKeyFile;
        }
        // host.builder
      ) otherBuilders;
      nix.settings.builders = "@${machinesLink}";
      nix.extraOptions = ''
        builders-use-substitutes = true
      ''; # allow builders to fetch built artifacts

      users = mkIf hostIsBuilder {
        users.${build-user} = {
          description = "Nix build farm user";
          group = build-user;
          isNormalUser = true;
          openssh.authorizedKeys.keys = lib.mapAttrsToList (
            _: host: ''from="${cfg.ipAddrs}",restrict,command="${lib.getExe builderGate}" ${host.pubKey}''
          ) otherHosts;
        };
        groups.${build-user} = { };
      };

      nix.settings.trusted-users = mkIf hostIsBuilder [ build-user ];

      environment.systemPackages = [ cli ];

      systemd.tmpfiles.settings."10-nix-build-farm".${stateDir}.d = {
        mode = "0755";
        user = "root";
        group = "root";
      };

      system.activationScripts.nix-build-farm = lib.stringAfter [ "etc" ] ''
        ${lib.getExe syncMachines}
      '';

      systemd.services.nix-build-farm-init = {
        description = "Initialize Nix build farm state";
        wantedBy = [ "multi-user.target" ];
        before = [ "nix-daemon.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = lib.getExe syncMachines;
        };
      };
    }
  );
}
