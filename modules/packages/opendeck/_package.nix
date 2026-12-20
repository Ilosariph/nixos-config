# OpenDeck (Tauri) from the upstream .deb; not in nixpkgs.
{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  wrapGAppsHook3,
  udevCheckHook,
  glib-networking,
  webkitgtk_4_1,
  gtk3,
  libsoup_3,
  openssl,
  fontconfig,
  dbus,
  systemd,
  libxcb,
  libxkbcommon,
  libX11,
  libXi,
  libayatana-appindicator,
  nodejs,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "opendeck";
  version = "2.14.3";

  src = fetchurl {
    url = "https://github.com/nekename/OpenDeck/releases/download/v${finalAttrs.version}/opendeck_${finalAttrs.version}_amd64.deb";
    hash = "sha256-Q2A2Qk05ztc1EFdSDFZGaejcGvbQHHL6F2PHshpSjXw=";
  };

  nativeBuildInputs = [ dpkg autoPatchelfHook wrapGAppsHook3 udevCheckHook ];

  buildInputs = [
    glib-networking
    webkitgtk_4_1
    gtk3
    libsoup_3
    openssl
    fontconfig
    dbus
    systemd # libudev
    libxcb
    libxkbcommon # bundled starterpack plugin
  ];

  # dlopen'd: tray icon, X11 input simulation
  runtimeDependencies = [ libayatana-appindicator libX11 libXi ];

  dontConfigure = true;
  dontBuild = true;
  doInstallCheck = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r usr/* $out/
    # Tauri resolves bundled plugins at <exe dir>/../lib/opendeck
    install -Dm644 etc/udev/rules.d/40-streamdeck.rules $out/lib/udev/rules.d/40-streamdeck.rules
    runHook postInstall
  '';

  # Node.js plugins run `node` from PATH
  preFixup = ''
    gappsWrapperArgs+=(--suffix PATH : ${lib.makeBinPath [ nodejs ]})
  '';

  meta = {
    description = "Stream Deck software supporting Elgato SDK plugins";
    homepage = "https://github.com/nekename/OpenDeck";
    license = lib.licenses.gpl3Plus;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "opendeck";
  };
})
