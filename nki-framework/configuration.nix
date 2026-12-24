# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{
  config,
  pkgs,
  lib,
  ...
}:

{
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
    # Fonts
    ../modules/personal/fonts
    # Encrypted DNS
    ../modules/services/edns
    # Wireless card
    ./wireless.nix
  ];

  # time.timeZone = "Asia/Seoul";
  # common.linux.networking.country = "KR";

  # Sops
  common.linux.sops.enable = true;
  common.linux.sops.file = ./secrets.yaml;

  sops.secrets."nix-build-farm/private-key" = {
    mode = "0400";
  };
  services.nix-build-farm.hostname = "framework";
  services.nix-build-farm.privateKeyFile = config.sops.secrets."nix-build-farm/private-key".path;

  # services.xserver.enable = true;
  # services.xserver.displayManager.sddm.enable = true;
  # services.xserver.displayManager.sddm.wayland.enable = true;
  services.desktopManager.plasma6.enable = true;

  # Power Management
  services.upower = {
    enable = true;
    criticalPowerAction = "Hibernate";

    usePercentageForPolicy = true;
    percentageCritical = 3;
    percentageLow = 10;
  };
  services.power-profiles-daemon.enable = true;
  # powerManagement.enable = true;
  # powerManagement.powertop.enable = true;
  services.logind.settings.Login.HandleLidSwitch = "sleep";

  # Re-enable eDP Panel Self Refresh (overrides nixos-hardware's 6.x workaround for drm/amd#3647).
  # If any display stutter/flicker occurs, set hardware.amdgpu.dcDebugMask.disablePsrSu = true;
  hardware.amdgpu.dcDebugMask.disablePsr = false;

  # Disable hardware PMU hard-lockup detector to save ~0.1-0.3W
  boot.kernel.sysctl."kernel.nmi_watchdog" = 0;

  # Quieter fan curve for Framework 13 (AMD Ryzen 7 7840U, TjMax 100°C)
  hardware.fw-fanctrl.settings = {
    defaultStrategy = "quiet";
    strategies.quiet = {
      fanSpeedUpdateFrequency = 5;
      movingAverageInterval = 45;
      speedCurve = [
        {
          temp = 0;
          speed = 0;
        }
        {
          temp = 55;
          speed = 0;
        }
        {
          temp = 68;
          speed = 15;
        }
        {
          temp = 75;
          speed = 28;
        }
        {
          temp = 82;
          speed = 50;
        }
        {
          temp = 90;
          speed = 85;
        }
        {
          temp = 95;
          speed = 100;
        }
      ];
    };
  };

  # Printing
  services.printing.drivers = with pkgs; [ epfl-cups-drivers ];

  # Enable touchpad support (enabled default in most desktopManager).
  services.libinput.enable = true;
  # Keyboard
  services.input-remapper.enable = true;
  services.input-remapper.serviceWantedBy = [ "multi-user.target" ];
  hardware.uinput.enable = true;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  common.linux.username = "nki";

  # Networking
  common.linux.networking = {
    hostname = "nki-framework";
    networks = {
      "10-wired" = {
        match = "en*";
        routeMetric = 100;
      };
      "20-wireless" = {
        match = "wlan*";
        routeMetric = 600;
      };
    };
    dnsServers = [ "127.0.0.1" ];
  };
  nki.services.edns.enable = true;
  nki.services.edns.ipv6 = true;

  # Backup home
  services.btrbk.extraPackages = with pkgs; [ sudo ];
  services.btrbk.instances.home = {
    onCalendar = "hourly";
    settings = {
      snapshot_preserve = "24h 30d 6m 1y";
      snapshot_preserve_min = "7d";
      volume."/" = {
        subvolume.home.snapshot_name = ".backups-home";
      };
    };
  };

  # Enable fingerprint auth for some stuff
  security.pam.services.sudo.fprintAuth = true;
  security.pam.services.swaylock.fprintAuth = true;
  security.pam.services.login.fprintAuth = true;

  # tinc network
  sops.secrets."tinc-private-key" = { };
  services.my-tinc = {
    enable = true;
    hostName = "framework";
    ed25519PrivateKey = config.sops.secrets."tinc-private-key".path;
    bindPort = 6565;
  };

  # Secrets
  # sops.defaultSopsFile = ./secrets.yaml;
  # sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

  services.avahi.enable = true;
  networking.firewall.allowedTCPPorts = [ 8010 ];

  systemd.services.framework-rebind-keys =
    let
      script = "${lib.getExe pkgs.framework-tool} --remap-key 4 4 0x0014";
    in
    {
      serviceConfig.Type = "oneshot";
      serviceConfig.ExecStart = script;
      serviceConfig.ExecStop = script;
      serviceConfig.RemainAfterExit = "yes";
      unitConfig.StopWhenUnneeded = "yes";
      wantedBy = [
        "multi-user.target"
        "sleep.target"
      ];
      before = [ "sleep.target" ];
    };

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  # Copy the NixOS configuration file and link it from the resulting system
  # (/run/current-system/configuration.nix). This is useful in case you
  # accidentally delete configuration.nix.
  # system.copySystemConfiguration = true;

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "22.05"; # Did you read the comment?
}
