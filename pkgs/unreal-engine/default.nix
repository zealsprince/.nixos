{
  lib,
  buildFHSEnv,
  writeShellScript,
  writeTextDir,
  makeDesktopItem,

  # The extracted prebuilt engine. Epic's build stays outside the store: it's
  # tens of gigabytes and needs Andrew's sign-in to download.
  ueRoot,
}:

let
  pname = "unreal-engine";

  editor = writeShellScript "unreal-editor" ''
    exec "${ueRoot}/Engine/Binaries/Linux/UnrealEditor" "$@"
  '';

  # .uproject has no registered MIME type. Its content is JSON, so the glob is
  # what tells it apart from any other JSON file.
  mimeInfo = writeTextDir "share/mime/packages/${pname}.xml" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <mime-info xmlns="http://www.freedesktop.org/standards/shared-mime-info">
      <mime-type type="application/x-uproject">
        <comment>Unreal Engine project</comment>
        <sub-class-of type="application/json"/>
        <glob pattern="*.uproject"/>
      </mime-type>
    </mime-info>
  '';

  desktopItem = makeDesktopItem {
    name = pname;
    desktopName = "Unreal Engine";
    genericName = "Game Engine";
    comment = "Unreal Editor";
    exec = "${pname} %f";

    # Read from the install so the icon matches whichever build is extracted.
    icon = "${ueRoot}/Engine/Source/Runtime/Launch/Resources/Linux/UnrealEngine.png";

    mimeTypes = [ "application/x-uproject" ];
    categories = [
      "Development"
      "IDE"
    ];
  };
in
# Epic's prebuilt Linux editor expects a regular FHS system. This package list
# is the one that got 5.9 to the editor UI, kept in step with the project
# flakes' `unreal` output.
buildFHSEnv {
  name = pname;
  runScript = editor;

  targetPkgs =
    pkgs: with pkgs; [
      vulkan-loader
      libGL
      libdrm
      mesa
      libgbm
      wayland
      libxkbcommon
      libx11
      libxcursor
      libxi
      libxrandr
      libxinerama
      libxext
      libxrender
      libxscrnsaver
      libxxf86vm
      libxcb
      libxcomposite
      libxdamage
      libxfixes
      alsa-lib
      libpulseaudio
      udev
      dbus
      zlib
      icu
      openssl
      krb5
      libunwind
      util-linux
      glib
      gtk3
      atk
      at-spi2-atk
      at-spi2-core
      cairo
      pango
      gdk-pixbuf
      nss
      nspr
      fontconfig
      freetype
      expat
      libsecret

      # The editor opens Epic sign-in pages through /usr/bin/xdg-open.
      xdg-utils

      stdenv.cc.cc.lib
    ];

  extraInstallCommands = ''
    install -Dm444 ${desktopItem}/share/applications/${pname}.desktop \
      $out/share/applications/${pname}.desktop

    install -Dm444 ${mimeInfo}/share/mime/packages/${pname}.xml \
      $out/share/mime/packages/${pname}.xml
  '';

  meta = {
    description = "Unreal Editor from an extracted prebuilt Linux build, in an FHS environment";
    homepage = "https://www.unrealengine.com";
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = pname;
  };
}
