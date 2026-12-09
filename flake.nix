{
  description = "nki's systems";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    nixos-hardware.url = "github:nixos/nixos-hardware";
    home-manager-unstable.url = "github:nix-community/home-manager";
    home-manager-unstable.inputs.nixpkgs.follows = "nixpkgs-unstable";
    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs-unstable";
    deploy-rs.url = "github:Serokell/deploy-rs";

    # --- Secure boot
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.1.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # --- Build tools
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    crane.url = "github:ipetkov/crane";
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    arion.url = "github:hercules-ci/arion";
    arion.inputs.nixpkgs.follows = "nixpkgs";

    # ---
    # Imported apps
    youmubot.url = "github:natsukagami/youmubot";
    mpd-mpris = {
      url = "github:natsukagami/mpd-mpris";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    dtth-phanpy.url = "git+ssh://gitea@git.dtth.ch/nki-dtth/phanpy?ref=dtth-fork";
    nix-gaming.url = "github:fufexan/nix-gaming";
    zen-browser.url = "github:youwen5/zen-browser-flake";
    niri.url = "github:epireyn/niri-flake";
    dms-unstable = {
      url = "github:duxlabs-dev/dux-shell";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    dms-plugin-registry = {
      url = "github:duxlabs-dev/dux-plugin-registry";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    tranquil.url = "git+https://tangled.org/tranquil.farm/tranquil-pds"; # atproto PDS
    tranquil.inputs.nixpkgs.follows = "nixpkgs-unstable";
    dtth-headscale-api.url = "git+ssh://gitea@git.dtth.ch/nki/dtth-headscale-api";
    kanji-drill.url = "git+ssh://gitea@git.dtth.ch/nki/kanji-drill";
    ss.url = "github:abap34/ss";
    ss.inputs.nixpkgs.follows = "nixpkgs-unstable";

    aagl.url = "github:ezKEa/aagl-gtk-on-nix";
    aagl.inputs.nixpkgs.follows = "nixpkgs-unstable";

    # --- Sources
    kakoune.url = "github:mawww/kakoune";
    kakoune.flake = false;
    kak-lsp.url = "github:kakoune-lsp/kakoune-lsp/v21.0.2";
    kak-lsp.flake = false;

    # ---
    # DEPLOYMENT ONLY! secrets
    secrets.url = "git+ssh://git@github.com/natsukagami/nix-deploy-secrets";
  };

  outputs =
    {
      self,
      flake-parts,
      nixpkgs,
      nixpkgs-unstable,
      deploy-rs,
      sops-nix,
      ...
    }@inputs:
    let
      overlays = import ./overlay.nix inputs;
      lib = nixpkgs.lib;

      # Every overlay from ./overlay.nix, composed into a single one. It is
      # exported as `overlays.default` and loaded into the nixpkgs that the
      # flake's own packages are built from, so `pkgs.nki-kakoune` and friends
      # mean the same thing here as they do in the systems.
      bunched-overlay = lib.composeManyExtensions overlays;

      pkgsFor =
        system:
        import nixpkgs-unstable {
          inherit system;
          config.allowUnfree = true;
          overlays = [ bunched-overlay ];
        };

      applyOverlays =
        { ... }:
        {
          nixpkgs.overlays = lib.mkAfter overlays;
        };

      nixpkgsAsRegistry_ =
        stable:
        { lib, ... }:
        {
          imports = [ applyOverlays ];
          nix.registry.current-system.flake = self;
          nix.registry.nixpkgs-unstable.flake = nixpkgs-unstable;
          nixpkgs.config.allowUnfree = true;
          nix.nixPath = lib.mkDefault [
            "nixpkgs-unstable=${nixpkgs-unstable}"
          ];
        };

      osuStable =
        { pkgs, ... }:
        {
          nix.settings = {
            substituters = [ "https://nix-gaming.cachix.org" ];
            trusted-public-keys = [ "nix-gaming.cachix.org-1:nbjlureqMbRAxR1gJ/f3hxemL9svXaZF/Ees8vCUUs4=" ];
          };
          environment.systemPackages = [
            inputs.nix-gaming.packages.${pkgs.stdenv.hostPlatform.system}.osu-stable
          ];
          programs.gamemode = {
            enable = true;
            enableRenice = true;
            settings = {
              general = {
                renice = 10;
              };

              custom = {
                start = "${pkgs.libnotify}/bin/notify-send 'GameMode started'";
                end = "${pkgs.libnotify}/bin/notify-send 'GameMode ended'";
              };
            };
          };
        };

      aagl =
        { pkgs, ... }:
        {
          imports = [ inputs.aagl.nixosModules.default ];
          nix.settings = inputs.aagl.nixConfig;
        };

      # Common Nix modules
      common-nix =
        stable:
        { ... }:
        {
          imports = [
            (nixpkgsAsRegistry_ stable)
            ./common.nix
            sops-nix.nixosModules.sops
          ];
        };
      common-nixos =
        stable:
        { ... }:
        {
          imports = [
            ./modules/my-tinc
            ./modules/common/linux
            (common-nix stable)
            inputs.secrets.nixosModules.common
            inputs.nix-gaming.nixosModules.pipewireLowLatency
            inputs.niri.nixosModules.niri
            inputs.lanzaboote.nixosModules.lanzaboote
          ];
        };

      mkPersonalSystem =
        nixpkgs-module: system:
        {
          configuration,
          homeManagerUsers ? { },
          extraModules ? [ ],
          includeCommonModules ? true,
        }:
        let
          home-manager-module = inputs.home-manager-unstable;
          dms = inputs.dms-unstable;

          withExtraHomeManagerModules =
            user: settings:
            { ... }:
            {
              imports = [
                dms.homeModules.dank-material-shell
                dms.homeModules.niri
                inputs.dms-plugin-registry.homeModules.default

                settings
              ];
            };
        in
        nixpkgs-module.lib.nixosSystem {
          inherit system;
          modules =
            (
              if includeCommonModules then
                [
                  (common-nixos nixpkgs-module)
                ]
              else
                [ ]
            )
            ++ [
              configuration
              # Home Manager
              home-manager-module.nixosModules.home-manager
              {
                home-manager.useGlobalPkgs = true;
                home-manager.useUserPackages = true;
                home-manager.users = builtins.mapAttrs withExtraHomeManagerModules homeManagerUsers;
              }
            ]
            ++ extraModules;
        };

      kakoune-unwrapped-from-pkgs =
        pkgs:
        pkgs.kakoune-unwrapped.overrideAttrs (attrs: {
          version = "r${builtins.substring 0 6 inputs.kakoune.rev}";
          src = inputs.kakoune;
          patches = [
            # patches in the original package was already applied
          ];
        });

      # This is highly advised, and will prevent many possible mistakes
      deploy-config = {
        nodes."nki-personal-do" = {
          hostname = "nki.personal";
          sshUser = "root";
          profiles.system = {
            user = "root";
            path = deploy-rs.lib.x86_64-linux.activate.nixos self.nixosConfigurations."nki-personal-do";
          };
        };
      };

    in
    flake-parts.lib.mkFlake { inherit inputs; } {
      # The systems `perSystem` runs for; the packages below are defined for each
      # of them, using that system's overlay-loaded nixpkgs.
      systems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];

      flake = {
        overlays = {
          default = bunched-overlay;
          kakoune = final: prev: {
            kakoune-unwrapped = kakoune-unwrapped-from-pkgs prev;
            nki-kakoune = final.callPackage ./packages/common/nki-kakoune { };
          };
        };

        # Home configuration
        nixosConfigurations."kagamiPC" = mkPersonalSystem nixpkgs-unstable "x86_64-linux" {
          configuration = ./nki-home/configuration.nix;
          homeManagerUsers.nki = import ./home/kagami-pc-home.nix;
          extraModules = [
            osuStable
            aagl
            inputs.dtth-headscale-api.nixosModules.default
          ];
        };
        # yoga g8 configuration
        nixosConfigurations."nki-yoga-g8" = mkPersonalSystem nixpkgs-unstable "x86_64-linux" {
          configuration = ./nki-yoga-g8/configuration.nix;
          homeManagerUsers.nki = import ./home/yoga.nix;
          extraModules = [
            (
              { ... }:
              {
                # Sets up secure boot
                common.linux.secureBoot.enable = true;
                common.linux.secureBoot.enableMeasuredBoot = true;
              }
            )
          ];
        };
        # framework configuration
        nixosConfigurations."nki-framework" = mkPersonalSystem nixpkgs-unstable "x86_64-linux" {
          configuration = ./nki-framework/configuration.nix;
          homeManagerUsers.nki = import ./home/nki-framework.nix;
          extraModules = [
            inputs.nixos-hardware.nixosModules.framework-13-7040-amd
          ];
        };

        # Mac mini: standalone home-manager, command-line tools only.
        #   nix run '.#home-manager' -- switch --flake '.#nki@mac-mini'
        homeConfigurations."nki@mac-mini" = inputs.home-manager-unstable.lib.homeManagerConfiguration {
          pkgs = import nixpkgs-unstable {
            system = "aarch64-darwin";
            config = import ./home/config.nix;
            inherit overlays;
          };
          modules = [
            ./home/mac-mini.nix
            inputs.secrets.homeManagerModules.mac-mini
          ];
        };

        # DigitalOcean node
        nixosConfigurations."nki-personal-do" = mkPersonalSystem nixpkgs "x86_64-linux" {
          configuration = ./nki-personal-do/configuration.nix;
          extraModules = [
            inputs.arion.nixosModules.arion
            inputs.youmubot.nixosModules.default
            inputs.secrets.nixosModules.nki-personal-do
            inputs.tranquil.nixosModules.default
            inputs.kanji-drill.nixosModules.default
          ];
        };

        deploy = deploy-config;
      };

      perSystem =
        { system, ... }:
        let
          pkgs = pkgsFor system;
        in
        {
          # The flake's packages are built from the same package set as the
          # systems: nixpkgs-unstable with `overlays.default` loaded.
          _module.args.pkgs = pkgs;

          packages = {
            # The `home-manager` command: always home-manager master, built against
            # nixpkgs-unstable (the input follows it).
            #   nix run '.#home-manager' -- switch --flake '.#nki@mac-mini'
            home-manager = inputs.home-manager-unstable.packages.${system}.home-manager;

            inherit (pkgs) nki-kakoune;
          }
          // lib.optionalAttrs (system == "x86_64-linux") {
            inherit (pkgs) openconnect-epfl limusic;
            deploy-rs = deploy-rs.packages.${system}.default;
          };

          apps = {
            deploy-rs = deploy-rs.apps.${system}.default;
          };

          devShells.default = pkgs.mkShell {
            buildInputs = [
              pkgs.sops
              pkgs.age
            ];
          };

          formatter = pkgs.nixfmt-tree;

          checks = deploy-rs.lib.${system}.deployChecks deploy-config;
        };
    };
}
