{
  description = "zealsprince's NixOS + Home Manager flake";

  inputs = {
    # NixOS official package source, using the 26.05 branch
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";

    # Unstable for bleeding-edge packages (e.g. newer Ollama)
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";

    # Last 26.05 rev with a working msitools. At 774debe (2026-10-02) its
    # msibuild tests fail on Hydra too, likely from the libgsf 1.14.59 bump,
    # and affinity-nix needs it to unpack the installer. Overlaid for msitools
    # only in hosts/ANDREW-DREAMREAPER/default.nix. Drop both once
    # nixpkgs.msitools.x86_64-linux is green on hydra's nixos/release-26.05.
    nixpkgs-msitools.url = "github:nixos/nixpkgs/c508844df6c28fa6dabc1b6af70f3ccbd65c5201";

    # Legacy TeamSpeak 3 client, removed from nixpkgs 26.05 along with the EOL
    # qt5 webengine. Jokler's flake carries the 25.11 derivation with webengine
    # swapped for a stub, so it builds against our nixpkgs without pulling in
    # the insecure qtwebengine. Only the "Browse Online" addons tab goes blank.
    # Wired up as an overlay in hosts/ANDREW-DREAMREAPER/default.nix and in
    # mkPkgs below for the standalone Home Manager configs.
    ts3-noweb = {
      url = "github:Jokler/ts3client-noweb-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    _1password-shell-plugins.url = "github:1Password/shell-plugins";

    # Home Manager, following the same release version
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lanzaboote = {
      url = "github:nix-community/lanzaboote";
    };

    zen-browser = {
      url = "github:youwen5/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Pinned to 3175c17: the following commit (daf5688, 2026-06-09) breaks the
    # Wayland KWin compositor on this host (RX 6900 XT / Navi 21), leaving no
    # display output. Bisected via single-input `nix flake update`. Bump only
    # after confirming a newer rev restores display. Do NOT let `nix flake
    # update` float this input past the pinned rev.
    kwin-effects-better-blur-dx = {
      url = "github:xarblu/kwin-effects-better-blur-dx/3175c1728ac855d54d7057de24508144bc42830b";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Meo98 fork of mrshmllow/affinity-nix: Intel Iris Xe fixes, d2d1 bezier
    # safety patches, DXVK 2.4.1 alongside vkd3d-proton. Same overlay attrs
    # (affinity-v3 etc.), so it's a drop-in swap.
    affinity-nix = {
      url = "github:Meo98/affinity-nix-fork";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nur = {
      url = "github:nix-community/NUR";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # mio-19 NUR (contains pkgs/plezy)
    mio19-nurpkgs = {
      url = "github:mio-19/nurpkgs";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Real dotfiles (Zsh/Vim/Tmux/scripts). Kept separate from Nix config.
    # Use the remote GitHub repo so it works on any machine and is pinned via flake.lock.
    dotfiles = {
      # point URL at url = "path:/home/user/.dotfiles"; if you want to quickly test
      # make sure to run `nix flake lock --update-input dotfiles` after any changes to update the lockfile with the new commit hash.
      url = "github:zealsprince/.dotfiles";
      flake = false;
    };

    neko-zed-dark = {
      url = "github:zealsprince/neko-zed-dark";
      flake = false;
    };

    # rox: gpui-based desktop music player. Its own flake exposes
    # packages.<system>.rox; wired into modules/home/packages/desktop.nix.
    # Follows unstable since upstream builds against nixos-unstable (newer
    # rust/gpui deps) rather than the pinned 26.05.
    rox = {
      url = "github:zealsprince/rox";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    # teamspeak-ical-autoaway: TeamSpeak away status from calendar meetings.
    # Exposes a Home Manager module, wired up in home.desktop.nix.
    teamspeak-ical-autoaway = {
      url = "github:zealsprince/teamspeak-ical-autoaway";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # streamrip dev branch (nixpkgs pins the v2.1.0 tag). Pinned via
    # flake.lock, bump with `nix flake update streamrip-src`.
    streamrip-src = {
      url = "github:nathom/streamrip/dev";
      flake = false;
    };

    # PhotoGIMP (Photoshop-style GIMP config overlay). Raw files, wired up
    # as a separate launcher in modules/home/packages/desktop.nix.
    photogimp = {
      url = "github:Diolinux/PhotoGIMP";
      flake = false;
    };

    # -------------------------------------------------------------------------
    # THEME INPUTS (placeholders you can swap out later)
    #
    # Goal:
    # - `hyprlands`: your Hyprland themes repo (pinned via flake.lock)
    #
    # Live iteration:
    # - keep a local checkout on disk (not a flake input)
    # - point your Home Manager module at that local path when you want fast edits
    #   (e.g. `~/Projects/hypr-themes/themes/<name>`)
    # -------------------------------------------------------------------------

    # Hyprland themes repo (raw files, not a flake)
    hyprlands = {
      url = "github:zealsprince/hyprlands";
      flake = false;
    };

    awww = {
      url = "git+https://codeberg.org/LGFae/awww";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    upf = {
      url = "github:Jokler/upf";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-unstable,
      lanzaboote,
      home-manager,
      ...
    }@inputs:
    let
      # Helper to instantiate pkgs for a specific system
      mkPkgs =
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfree = true;
          config.permittedInsecurePackages = import ./modules/permitted-insecure.nix;
          overlays = [
            inputs.nur.overlays.default
            inputs.affinity-nix.overlays.default
            inputs.ts3-noweb.overlays.default
            (final: prev: {
              inetutils =
                if prev.stdenv.hostPlatform.isDarwin then
                  prev.inetutils.overrideAttrs (old: {
                    NIX_CFLAGS_COMPILE = (old.NIX_CFLAGS_COMPILE or [ ]) ++ [
                      "-Wno-error=format-security"
                    ];
                  })
                else
                  prev.inetutils;
            })
            (final: prev: {
              python313Packages =
                if prev ? python313Packages then
                  prev.python313Packages.overrideScope (
                    pyFinal: pyPrev: {
                      jeepney = pyPrev.jeepney.overridePythonAttrs (old: {
                        doCheck = false;
                        doInstallCheck = false;
                        pythonImportsCheck = [ ];
                      });
                    }
                  )
                else
                  prev.python313Packages;
              python3Packages = prev.python3Packages.overrideScope (
                pyFinal: pyPrev: {
                  jeepney = pyPrev.jeepney.overridePythonAttrs (old: {
                    doCheck = false;
                    doInstallCheck = false;
                    # jeepney 0.9's import check pulls in jeepney.io.trio, which
                    # needs `outcome`, missing on python 3.14. Skip the check.
                    pythonImportsCheck = [ ];
                  });
                }
              );
            })
          ];
        };

      mkPkgsUnstable =
        system:
        import nixpkgs-unstable {
          inherit system;
          config.allowUnfree = true;
          overlays = [
            inputs.nur.overlays.default
            (final: prev: {
              # TestVersionWithoutHostname runs sandbox-exec, and macOS won't
              # nest it inside the Nix build sandbox. Go keeps only the last
              # -skip, so upstream's skip is folded into this one.
              flyctl =
                if prev.stdenv.hostPlatform.isDarwin then
                  prev.flyctl.overrideAttrs (old: {
                    checkFlags = [
                      "-skip=^(TestSetupGitHubActionsToken|TestVersionWithoutHostname)$"
                    ];
                  })
                else
                  prev.flyctl;
            })
            (final: prev: {
              inetutils =
                if prev.stdenv.hostPlatform.isDarwin then
                  prev.inetutils.overrideAttrs (old: {
                    NIX_CFLAGS_COMPILE = (old.NIX_CFLAGS_COMPILE or [ ]) ++ [
                      "-Wno-error=format-security"
                    ];
                  })
                else
                  prev.inetutils;
            })
            (final: prev: {
              python313Packages =
                if prev ? python313Packages then
                  prev.python313Packages.overrideScope (
                    pyFinal: pyPrev: {
                      jeepney = pyPrev.jeepney.overridePythonAttrs (old: {
                        doCheck = false;
                        doInstallCheck = false;
                        pythonImportsCheck = [ ];
                      });
                    }
                  )
                else
                  prev.python313Packages;
              python3Packages = prev.python3Packages.overrideScope (
                pyFinal: pyPrev: {
                  jeepney = pyPrev.jeepney.overridePythonAttrs (old: {
                    doCheck = false;
                    doInstallCheck = false;
                    # jeepney 0.9's import check pulls in jeepney.io.trio, which
                    # needs `outcome`, missing on python 3.14. Skip the check.
                    pythonImportsCheck = [ ];
                  });
                }
              );
            })
          ];
        };

      # Modules that only make sense on the Macs, kept out of ./home.nix so the
      # Linux hosts never evaluate them. The model servers are the case in
      # point: they point tools installed outside Nix at an external volume
      # under /Volumes, neither of which exists on Linux, where Ollama runs as a
      # system service instead (my.services.ollama).
      darwinOnlyModules = [
        ./modules/home/darwin/ai-external.nix
      ];

      # Helper to create a standalone Home Manager configuration
      mkHome =
        {
          system,
          username,
          modules ? [ ],
        }:
        home-manager.lib.homeManagerConfiguration {
          pkgs = mkPkgs system;

          extraSpecialArgs = {
            inherit inputs;
            pkgs-unstable = mkPkgsUnstable system;
            pkgs-ollama = mkPkgsUnstable system;
          };

          modules = [
            inputs.agenix.homeManagerModules.default
            inputs.nur.modules.homeManager.default
            inputs.nur.legacyPackages.${system}.repos.charmbracelet.modules.homeManager.crush

            # Main configuration
            ./home.nix

            # Crush configuration (extracted)
            ./modules/home/crush.nix

            # Set platform-specific details
            {
              my.home.base.username = username;
              my.home.base.homeDirectory =
                if system == "aarch64-darwin" then "/Users/${username}" else "/home/${username}";
            }
          ]
          ++ modules;
        };
    in
    {
      # -----------------------------------------------------------------------
      # NixOS configurations (host modules)
      # -----------------------------------------------------------------------
      nixosConfigurations = {
        ANDREW-DREAMREAPER = nixpkgs.lib.nixosSystem {

          # Pass inputs to modules so modules can reference flake inputs when needed
          specialArgs = {
            inherit inputs;
            pkgs-unstable = mkPkgsUnstable "x86_64-linux";
            pkgs-ollama = mkPkgsUnstable "x86_64-linux";
          };

          modules = [
            { nixpkgs.hostPlatform = "x86_64-linux"; }
            inputs.nur.modules.nixos.default
            inputs.nur.legacyPackages.x86_64-linux.repos.charmbracelet.modules.nixos.crush
            inputs.agenix.nixosModules.default

            # Host entrypoint (imports hardware + host boot + reusable modules)
            ./hosts/ANDREW-DREAMREAPER/default.nix

            # Home Manager as a NixOS module (host selects which HM "profile" to use)
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;

              # Pass inputs to home-manager modules as well (optional)
              home-manager.extraSpecialArgs = {
                inherit inputs;
                pkgs-unstable = mkPkgsUnstable "x86_64-linux";
                pkgs-ollama = mkPkgsUnstable "x86_64-linux";
              };

              home-manager.backupFileExtension = "backup";

              # Desktop host uses the desktop HM profile.
              # (The desktop profile should import ./home.nix as a base)
              home-manager.users.zealsprince = {
                imports = [
                  inputs.agenix.homeManagerModules.default
                  # No NUR home module here: it only sets nixpkgs.overlays, which
                  # the nixos module above already applies to the global pkgs
                  # this profile uses, and home-manager is dropping support for
                  # nixpkgs.* options together with useGlobalPkgs.
                  inputs.nur.legacyPackages.x86_64-linux.repos.charmbracelet.modules.homeManager.crush
                  ./home.desktop.nix
                  ./modules/home/crush.nix
                ];

                # AMD-specific desktop addons (ROCm, etc.)
                my.home.packages.desktop.amd.enable = true;

                # Keep depot captures on the Zeal data mount, not ~/Sharing.
                my.home.depot.screenshotDir = "/mnt/Zeal/Andrew/Sharing/Screenshots";
                my.home.depot.clipboardDir = "/mnt/Zeal/Andrew/Sharing/Clipboards";

                # Spectacle saves locally to the same Sharing tree (off Dropbox).
                my.home.wm.plasma6.spectacle.imageSaveLocation = "/mnt/Zeal/Andrew/Sharing/Screenshots";
                my.home.wm.plasma6.spectacle.videoSaveLocation = "/mnt/Zeal/Andrew/Sharing/Screencasts";
              };
            }

            # Lanzaboote module (host module enables/configures it)
            lanzaboote.nixosModules.lanzaboote

            # Shell plugins module (used by system config)
            inputs._1password-shell-plugins.nixosModules.default
          ];
        };
      };

      # -----------------------------------------------------------------------
      # Home Manager configurations (works on NixOS and non-NixOS "nix only")
      # -----------------------------------------------------------------------
      homeConfigurations = {
        # Linux (legacy default)
        zealsprince = mkHome {
          system = "x86_64-linux";
          username = "zealsprince";
        };

        # macOS (Apple Silicon) - Autodetected by hostname if you use `home-manager switch --flake .`
        andrew = mkHome {
          system = "aarch64-darwin";
          username = "andrew";
          modules = darwinOnlyModules;
        };

        # Explicit macOS target
        zealsprince-mac = mkHome {
          system = "aarch64-darwin";
          username = "andrew";
          modules = darwinOnlyModules;
        };

        # Desktop Home Manager profile (GUI + WM + desktop package sets).
        # Typically used on Linux.
        zealsprince-desktop = home-manager.lib.homeManagerConfiguration {
          pkgs = mkPkgs "x86_64-linux";

          extraSpecialArgs = {
            inherit inputs;
            pkgs-unstable = mkPkgsUnstable "x86_64-linux";
            pkgs-ollama = mkPkgsUnstable "x86_64-linux";
          };

          modules = [
            inputs.agenix.homeManagerModules.default
            inputs.nur.modules.homeManager.default
            inputs.nur.legacyPackages.x86_64-linux.repos.charmbracelet.modules.homeManager.crush
            ./home.desktop.nix
            ./modules/home/crush.nix
            {
              my.home.base.username = "zealsprince";
              my.home.base.homeDirectory = "/home/zealsprince";
            }
          ];
        };
      };
    };
}
