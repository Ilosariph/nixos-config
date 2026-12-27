# games-landingpage devshell: landing page server + offline app (Capacitor Android APK).
#   npm run app:sync && npm run android:sync && npm run android:apk
{ pkgs ? import <nixpkgs> {
    config.allowUnfree = true;
    config.android_sdk.accept_license = true;
  }, ... }:
let
  # Versions from android/variables.gradle (compileSdk 37) + build-tools used by AGP.
  sdk = (pkgs.androidenv.composeAndroidPackages {
    platformVersions = [ "37" ];
    buildToolsVersions = [ "36.0.0" ];
    includeEmulator = false;
    includeSystemImages = false;
    includeNDK = false;
  }).androidsdk;
  sdkRoot = "${sdk}/libexec/android-sdk";
in
pkgs.mkShell {
  buildInputs = with pkgs; [
    nodejs_24 # Capacitor CLI needs Node >= 24
    jdk21
    gh
    sdk
  ];
  ANDROID_HOME = sdkRoot;
  ANDROID_SDK_ROOT = sdkRoot;
  # aapt2 from Maven is dynamically linked and fails on NixOS; use the SDK's.
  GRADLE_OPTS = "-Dorg.gradle.project.android.aapt2FromMavenOverride=${sdkRoot}/build-tools/36.0.0/aapt2";
}
