{
  config,
  lib,
  pkgs,
  pkgs-unstable,
  pkgs-ollama,
  inputs,
  ...
}:

let
  # SDDM (Login Screen) background (Breeze theme)
  #
  # SDDM runs before any user session exists, so it cannot reliably read files
  # from your home directory (e.g. /home/zealsprince/Desktop/background.jpg).
  #
  # Place `background.jpg` next to this file:
  #   `.nixos/hosts/ANDREW-DREAMREAPER/background.jpg`
  sddmBackgroundImage = pkgs.runCommand "sddm-background-image" { } ''
    cp ${./background.jpg} $out
  '';
in

{

  # ===========================================================================
  # Networking sysctls
  # ===========================================================================
  # Required for routing/NAT (e.g. container networking). If this is 0, Docker
  # containers typically can't reach the internet.
  boot.kernel.sysctl = {
    "net.ipv4.ip_forward" = 1;

    # Ensure IPv6 is not disabled for interfaces. Required for Mullvad's
    # userspace WireGuard (used when DAITA is enabled) to set IPv6 addresses
    # on TUN devices.
    "net.ipv6.conf.all.disable_ipv6" = 0;
    "net.ipv6.conf.default.disable_ipv6" = 0;
  };

  # Disable hibernation (suspend-to-disk) since we use ephemeral encrypted swap.
  # The swap key is randomized on every boot, so resuming is impossible.
  systemd.targets.hibernate.enable = false;
  systemd.targets.hybrid-sleep.enable = false;

  imports = [
    ./hardware-configuration.nix

    # Host-specific boot / platform details live here so they don't leak into
    # reusable configs or non-NixOS usage.
    ./boot.nix

    # Encrypted swap (random key each boot)
    ./swap.nix

    # Storage / mounts
    ../../modules/nixos/storage/auto-mounts.nix

    # Cap kernel write buffering so copy progress and unmounts are honest
    ../../modules/nixos/storage/writeback.nix

    # Polkit rules (host-specific)
    ./polkit-udisks2.nix

    # Common, reusable NixOS modules (kept host-agnostic)
    ../../modules/nixos/common.nix
    ../../modules/nixos/desktop/plasma6.nix
    ../../modules/nixos/desktop/hyprland.nix
    ../../modules/nixos/programs/1password.nix
    ../../modules/nixos/security/howdy.nix
    ../../modules/nixos/services.nix

    # Hardware support modules (all gated behind `my.hardware.*` below)
    ../../modules/nixos/hardware/flexbar.nix
    ../../modules/nixos/hardware/openrgb.nix
    ../../modules/nixos/hardware/firewire-dv.nix

    # Desktop package sets:
    # - `desktop.nix` is DE-agnostic GUI apps (safe for Hyprland, etc.)
    # - `desktop.plasma.nix` is Plasma/KDE-specific apps/utilities
    ../../modules/nixos/packages/desktop.nix
    ../../modules/nixos/packages/desktop.plasma.nix
    ../../modules/nixos/packages/desktop.hyprland.nix

    # Host-only custom (niche) packages
    ../../modules/nixos/packages/custom.nix
  ];

  # ===========================================================================
  # RAM disk (tmpfs)
  # ===========================================================================
  #
  # This creates a 4GiB tmpfs at /ramdisk. Programs can run from it: test
  # builds and packaged renderers get exercised straight out of scratch space.
  fileSystems."/ramdisk" = {
    device = "tmpfs";
    fsType = "tmpfs";
    options = [
      "size=4G"
      "mode=1777"
      "nosuid"
      "nodev"
    ];
  };

  # Ensure the mountpoint has the desired owner/group/mode after it's mounted.
  #
  # NOTE: `mode=...` in the tmpfs mount options affects the root of the tmpfs,
  # but enforcing owner/group is best done via tmpfiles.
  systemd.tmpfiles.rules = [
    "d /ramdisk 1777 zealsprince users - -"
  ];

  nixpkgs.overlays = [
    # Affinity v3/v2 packages are unfree upstream and must be consumed through
    # this overlay (direct package consumption is deprecated). The overlay lets
    # them respect this host's `nixpkgs.config.allowUnfree`.
    inputs.affinity-nix.overlays.default
    # Legacy TeamSpeak 3 client (gone from nixpkgs 26.05) with qtwebengine
    # stubbed out. See the input comment in flake.nix.
    inputs.ts3-noweb.overlays.default
    (final: prev: {
      # Workaround: TeamSpeak 3 blocks logout/shutdown via session manager.
      # We unset SESSION_MANAGER so it doesn't register itself. Goes through
      # qtWrapperArgs so it lands on the same wrapper the package already makes.
      teamspeak3 = prev.teamspeak3.overrideAttrs (old: {
        qtWrapperArgs = (old.qtWrapperArgs or [ ]) ++ [ "--unset SESSION_MANAGER" ];
      });
      zen-browser = inputs.zen-browser.packages.${prev.stdenv.hostPlatform.system}.zen-browser;

      # gsr only re-opens a portal stream that sits paused for 3s. When the
      # monitors drop out on unlock, the stream goes paused -> error in the
      # same instant, so it never restarts and the replay buffer keeps the
      # last frame (the lock screen) forever. Count error as paused so the
      # restart path picks it up.
      gpu-screen-recorder = prev.gpu-screen-recorder.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace src/pipewire_video.c \
            --replace-fail 'if(new_state == PW_STREAM_STATE_PAUSED) {' \
                           'if(new_state == PW_STREAM_STATE_PAUSED || new_state == PW_STREAM_STATE_ERROR) {'
        '';
      });

      # Broken on the current 26.05 rev. See the nixpkgs-msitools input.
      msitools = inputs.nixpkgs-msitools.legacyPackages.${prev.stdenv.hostPlatform.system}.msitools;
    })
  ];

  my.services.openlinkhub.enable = true;
  my.services.opensnitch = {
    enable = true;
    monitorMethod = "ebpf";
    agentUser = "zealsprince";
  };
  my.services.mullvad = {
    enable = true;
    # This is the CLI/daemon package, not the GUI. Newer nixpkgs split the two:
    # `mullvad` ships mullvad-daemon, the CLI, and mullvad-exclude, while
    # `mullvad-vpn` is now GUI-only. The daemon service must point here or its
    # ExecStart resolves to a mullvad-daemon binary that doesn't exist. The GUI
    # app is installed separately in the desktop package set.
    #
    # Unstable also gets us the userspace WireGuard (DAITA) IPv6 setup fix
    # (os error 2), and keeps the daemon version matched to the GUI.
    package = pkgs-unstable.mullvad;
  };
  services.ollama = {
    enable = true;
    package = pkgs-ollama.ollama-rocm;
    rocmOverrideGfx = "10.3.0";
  };

  # ===========================================================================
  # SDDM (Login Screen) background (Breeze theme)
  #
  # SDDM runs before any user session exists, so it cannot reliably read files
  # from your home directory (e.g. /home/zealsprince/Desktop/background.jpg).
  #
  # This installs a `theme.conf.user` override into the system profile so the
  # default Breeze theme uses your chosen background.
  #
  # Notes:
  # - Place `background.jpg` next to this file:
  #   `.nixos/hosts/ANDREW-DREAMREAPER/background.jpg`
  # - Rebuild after adding the file.
  # ===========================================================================

  # ===========================================================================
  # Host identity / networking (host-specific)
  # ===========================================================================
  networking.hostName = "ANDREW-DREAMREAPER";
  networking.networkmanager.enable = true;

  # ===========================================================================
  # Enable reusable module options for this host
  # ===========================================================================
  my.services.ckb-next.enable = true;

  # Corsair Virtuoso: set hardware sidetone at login (via ALSA amixer)
  my.services.virtuosoSidetone = {
    enable = true;
    level = 23;
  };

  my.services.samba.enable = true;

  # iPhone USB support: file access in Dolphin (afc://) and idevice* tools.
  my.services.idevice.enable = true;

  # Flatpak: rox ships a bundle, and once it's on Flathub releases publish
  # without me in the loop. Installed here so I can run the Flatpak the way a
  # user gets it and catch sandbox regressions (tray, MPRIS, portals) that no
  # other channel would show.
  my.services.flatpak.enable = true;

  # Hardware modules (modules/nixos/hardware/)

  # FlexBar macro pad: udev permissions for FlexDesigner.
  my.hardware.flexbar.enable = true;

  # OpenRGB: AMD SMBus driver support on this board.
  my.hardware.openrgb = {
    enable = true;
    motherboard = "amd";
  };

  # MiniDV tape capture off the Sony DCR-HC20 over the PCIe FireWire card.
  my.hardware.firewireDv.enable = true;

  my.desktop.plasma6 = {
    enable = true;
    videoDrivers = [ "amdgpu" ];
    defaultSession = "plasma";

    # Revert SDDM to X11 to avoid flickering (likely caused by Wayland VRR)
    sddm = {
      enable = true;
      wayland = false;
      forceWaylandDisplayServer = false;
    };

    xkb = {
      layout = "us";
      variant = "";
    };
  };

  # Enable Hyprland alongside Plasma (selectable at SDDM login screen).
  my.desktop.hyprland = {
    enable = true;

    # Takes pkgs.hyprland from the module default. Was pinned to
    # pkgs-unstable.hyprland, but unstable's 0.56.1 can't build against its own
    # glaze 8.0.0 (CMake wants 7...<8), so stay on the main channel.
  };

  my.programs._1password = {
    enable = true;
    polkitPolicyOwners = [ "zealsprince" ];
    allowedBrowsers = [
      "firefox"
      "firefox-devedition"
      "zen"
    ];
  };

  my.security.howdy = {
    enable = true;
    devicePath = "/dev/video0";
    timeout = 3;

    noConfirmation = true;
    abortIfSsh = true;

    pam = {
      enableSudo = true;
      enableKde = true;
      force = true;
    };
  };

  # ===========================================================================
  # Windows apps via WinApps-style integration (KVM/libvirt + RDP)
  # ===========================================================================
  my.virtualisation.winapps = {
    enable = true;

    # NAT-only: keep libvirt's default NAT network.
    #
    # Recommended approach: forward a host port to the VM's 3389 and point the
    # launchers at localhost. For example: 127.0.0.1:13389 -> VM:3389
    #
    # If you haven't set up a forward yet, you can temporarily point `host` at the
    # VM's NAT IP (e.g. 192.168.122.x), but that tends to change.
    host = "127.0.0.1";
    port = 13389;

    # Optional but nice: share files between Linux and Windows via RDP drive redirects.
    drives = {
      "Downloads" = "/home/zealsprince/Downloads";
      "Zeal" = "/mnt/Zeal";
    };

    # Add your Windows username here if you want. Leaving it null may prompt.
    # username = "YourWindowsUser";

    # Do NOT put passwords in Nix config (it can end up in the Nix store).
    password = null;

    apps = {
      # "Affinity Photo" = {
      #   desktopName = "Affinity Photo (Windows)";
      #   categories = [ "Graphics" ];
      #   icon = "applications-graphics";

      #   # Adjust path to match the actual Affinity install location in your VM.
      #   remoteProgram = "C:\\Program Files\\Affinity\\Photo 2\\Photo.exe";
      # };
    };
  };

  # ===========================================================================
  # Storage (host-specific automounts)
  # ===========================================================================
  # These mount at boot with nofail, so a missing or slow drive can't block it.
  # Device paths here use stable /dev/disk/by-uuid identifiers.
  my.storage.autoMounts = {
    enable = true;

    # Match ownership/permissions to your primary user.
    ownerUid = 1000;
    ownerGid = 100;
    umask = "0002";

    # If a drive is unplugged/slow, don't hang anything.
    deviceTimeoutSec = 10;
    mountTimeoutSec = 30;
    idleTimeoutSec = 300;

    # All fixed internal disks, so automount stays off. Mounting at boot keeps
    # autofs out of the mount table, which is what KDE needs before it will put
    # a recycling bin on a drive. It also means they stay mounted rather than
    # dropping out after idleTimeoutSec.
    mounts = {
      Strike = {
        device = "/dev/disk/by-label/Strike";
        mountPoint = "/mnt/Strike";
        fsType = "ext4";
        automount = false;
      };

      Storage = {
        device = "/dev/disk/by-label/Storage";
        mountPoint = "/mnt/Storage";
        fsType = "exfat";
        automount = false;
      };

      Media = {
        device = "/dev/disk/by-label/Media";
        mountPoint = "/mnt/Media";
        fsType = "xfs";
        automount = false;
      };

      Zeal = {
        device = "/dev/disk/by-label/Zeal";
        mountPoint = "/mnt/Zeal";
        fsType = "exfat";
        automount = false;
      };
    };
  };

  # ===========================================================================
  # Host-local overrides / quirks
  # ===========================================================================
  # Keep per-machine tweaks here rather than in common modules.

  # Enable nix-ld to support Zed LSPs and other downloaded binaries
  programs.nix-ld.enable = true;

  # KDE Partition Manager
  programs.partition-manager.enable = true;

  # Steam (host needs 32-bit OpenGL/Vulkan userspace for Steam + many games)
  programs.steam.enable = true;

  # Enable GPU Screen Recorder. You'll probably want to include the GTK package as well in your desktop packages.
  programs.gpu-screen-recorder.enable = true;

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
    extraPackages = with pkgs; [
      rocmPackages.clr.icd
      rocmPackages.hiprt
    ];
  };

  environment.systemPackages = with pkgs; [
    rocmPackages.rocminfo

    # Printing/scanning utilities
    system-config-printer
    cups-filters

    # SDDM (Login Screen) background override for Breeze theme.
    (pkgs.writeTextDir "share/sddm/themes/breeze/theme.conf.user" ''
      [General]
      background = "${sddmBackgroundImage}"
    '')
  ];

  # Symlink the kernel-specific OpenSnitch eBPF modules so the daemon finds them.
  environment.etc."opensnitchd/opensnitch.o".source =
    "${config.boot.kernelPackages.opensnitch-ebpf}/etc/opensnitchd/opensnitch.o";
  environment.etc."opensnitchd/opensnitch-procs.o".source =
    "${config.boot.kernelPackages.opensnitch-ebpf}/etc/opensnitchd/opensnitch-procs.o";
  environment.etc."opensnitchd/opensnitch-dns.o".source =
    "${config.boot.kernelPackages.opensnitch-ebpf}/etc/opensnitchd/opensnitch-dns.o";

  # Ensure the user exists on this host (can be moved to a reusable "profile"
  # module later if multi-user support is needed).
  users.users.zealsprince = {
    isNormalUser = true;
    description = "Andrew Lake";

    # libvirt: manage VMs from virt-manager without sudo
    extraGroups = [
      "networkmanager"
      "wheel"
      "video"
      "plugdev"
      "libvirtd"
      "scanner"
      "lp"
      "sambashare"
    ];

    shell = pkgs.zsh;
  };

  # ===========================================================================
  # Docker (rootless)
  # ===========================================================================
  virtualisation.docker = {
    # Disable the system-wide Docker daemon (rootful).
    enable = false;

    # Run Docker as a per-user service instead.
    rootless = {
      enable = true;
      setSocketVariable = true;
    };
  };

  # Keep user services running after logout so rootless Docker containers persist.
  users.users.zealsprince.linger = true;

  # ===========================================================================
  # Bluetooth
  # ===========================================================================
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
    settings = {
      Policy = {
        # Enable all controllers when they are found. This includes
        # adapters present on start as well as adapters that are plugged
        # in later on. Defaults to 'true'.
        AutoEnable = true;
      };
    };
  };

  services.blueman.enable = true;

  # ===========================================================================
  # Scanning (SANE) + Printing (CUPS) + network discovery ("Scan to PC")
  # ===========================================================================
  #
  # Notes:
  # - Scanning apps (Simple Scan, Skanlite, etc.) use SANE.
  # - Many modern network scanners use eSCL (AirScan) and/or WSD discovery.
  # - Printing is via CUPS; driver coverage is handled via gutenprint + vendor
  #   drivers where available (Epson).
  # - Avahi (mDNS/Bonjour) helps printers/scanners show up automatically on LAN.
  #
  # If you have a USB device, the relevant udev permissions are handled by the
  # `scanner` and `lp` groups below.
  hardware.sane.enable = true;

  # Recommended backends:
  # - `sane-airscan` for eSCL/AirScan network scanners (common for "scan to PC").
  # - `hplipWithPlugin` is useful for many HP devices (optional but often needed).
  hardware.sane.extraBackends = with pkgs; [
    sane-airscan
    hplipWithPlugin
    epkowa
    utsushi
  ];

  services.udev.packages = with pkgs; [
    utsushi
  ];

  # Printing (CUPS)
  services.printing = {
    enable = true;

    # Broad driver coverage:
    # - gutenprint: large set of PPDs for many inkjets/lasers (incl. many Epson)
    # - epson-escpr / epson-escpr2: Epson's ESC/P-R driver(s) for many models
    drivers = with pkgs; [
      gutenprint
      epson-escpr
      epson-escpr2
    ];
  };

  # Optional but commonly needed GUI and tools (especially on KDE/Plasma) are
  # included in the existing `environment.systemPackages` list above.

  # Make sure your user can access scanners/printers.
  # (Handled in the primary `users.users.zealsprince.extraGroups` definition above.)

  # mDNS discovery for network printers/scanners (AirPrint/AirScan style)
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
  };

  # If your host firewall is enabled, allow common discovery/scan-to-PC ports.
  networking.firewall.allowedTCPPorts = [
    5357 # WSD (Web Services on Devices)
    8612 # eSCL (AirScan) - common
    24800 # Deskflow server
  ];

  # UDP 5353 is mDNS (Avahi); handled via `services.avahi.openFirewall = true`.

  # ===========================================================================
  # Corsair Virtuoso - permissions + auto-apply sidetone on device arrival
  # ===========================================================================
  # - HeadsetControl talks to the headset via /dev/hidraw*; opening needs permissions.
  # - Virtuoso sidetone is exposed via ALSA ("Sidetone" mixer control).
  #   We want sidetone to be re-applied every time the device shows up (USB add/change).
  services.udev.extraRules = lib.mkAfter ''
    # Corsair Virtuoso Wireless (dongle mode): allow non-root hidraw access
    KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="1b1c", ATTRS{idProduct}=="0a42", MODE="0660", GROUP="plugdev"
    # Corsair Virtuoso USB (wired mode): allow non-root hidraw access
    KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="1b1c", ATTRS{idProduct}=="0a49", MODE="0660", GROUP="plugdev"

    # Trigger sidetone apply whenever the Virtuoso USB device appears.
    # (We match both dongle and wired modes.)
    ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="1b1c", ATTR{idProduct}=="0a42", TAG+="systemd", ENV{SYSTEMD_WANTS}+="virtuoso-sidetone.service"
    ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="1b1c", ATTR{idProduct}=="0a49", TAG+="systemd", ENV{SYSTEMD_WANTS}+="virtuoso-sidetone.service"
  '';

  # ===========================================================================
  # Workaround: TeamSpeak 3 cancels shutdown
  # ===========================================================================
  # TeamSpeak 3 sometimes cancels the shutdown sequence (e.g. "Warn on close" dialog).
  # We register a service to kill it when the shutdown target is reached.
  # IMPORTANT: You'll also want to remove the "disconnect" notification sound.
  systemd.services.kill-teamspeak-on-shutdown = {
    description = "Kill TeamSpeak 3 before shutdown";
    wantedBy = [
      "halt.target"
      "reboot.target"
      "shutdown.target"
      "poweroff.target"
    ];
    before = [
      "halt.target"
      "reboot.target"
      "shutdown.target"
      "poweroff.target"
    ];
    unitConfig = {
      DefaultDependencies = false;
    };
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.procps}/bin/pkill -9 -f ts3client || true";
    };
  };

  # Keep state version pinned per-host.
  system.stateVersion = "25.11";
}
