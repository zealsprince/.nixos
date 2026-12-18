{ pkgs, ... }:

/*
  Host-only custom packages module (niche tooling)

  Intent:
  - Keep "rare/specialized" apps out of shared package sets like `packages/desktop.nix`.
  - Import this module only from the specific host(s) that need the tooling, e.g.
      `./hosts/<HOST>/default.nix` -> `imports = [ ... ../../modules/nixos/packages/custom.nix ];`

  Notes:
  - Repo-local packages live under `.nixos/pkgs/*`.
  - This file is located at `.nixos/modules/nixos/packages/custom.nix`, so the path
    to `.nixos/pkgs/...` is `../../../pkgs/...`.
*/

let
  campdown = pkgs.callPackage ../../../pkgs/campdown { };
  flex-designer = pkgs.callPackage ../../../pkgs/flex-designer { };
  gamemaker-beta = pkgs.callPackage ../../../pkgs/gamemaker-beta { };
  invoke-ai = pkgs.callPackage ../../../pkgs/invoke-ai { };
  steam-runtime-scout-sdk = pkgs.callPackage ../../../pkgs/steam-runtime-scout-sdk { };

  # The engine itself is extracted by hand onto the Strike mount.
  unreal-engine = pkgs.callPackage ../../../pkgs/unreal-engine {
    ueRoot = "/mnt/Strike/Unreal Engine";
  };
in
{
  environment.systemPackages = [
    campdown
    flex-designer
    gamemaker-beta
    invoke-ai
    unreal-engine

    # FlexDesigner runtime deps (per upstream "apt-get install ..."):
    # - python3-pyaudio -> Python + PyAudio
    # - xdotool        -> X11 automation tool
    # - libvips        -> image processing library
    pkgs.python3
    pkgs.python3Packages.pyaudio
    pkgs.xdotool
    pkgs.vips
  ];

  # GameMaker's Ubuntu target builds chroot into a Steam Runtime SDK sysroot at
  # its default steamrt_sdk_dir. L+ so a version bump repoints the link.
  systemd.tmpfiles.rules = [
    "L+ /opt/steam-runtime - - - - ${steam-runtime-scout-sdk}"
  ];
}
