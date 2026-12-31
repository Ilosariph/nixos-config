# Nimble: Swifty-compatible Arma 3 mod sync CLI; not in nixpkgs.
{ lib, rustPlatform, fetchFromGitHub }:
rustPlatform.buildRustPackage {
  pname = "nimble";
  version = "0.1.0-unstable-2024-12-31";

  src = fetchFromGitHub {
    owner = "vitorhnn";
    repo = "nimble";
    rev = "0b2d5f9d5c04f92267671fd66cc58a16c4fcb3ce";
    hash = "sha256-giPqA+e84dzpYRtRlVdHLacetvtUSYbohU2lwL22T9w=";
  };

  cargoHash = "sha256-h7I0DYTaH6buXlwqHis+HKrTTHWXys2B90uXPfEEsWM=";

  # Parallel downloads (NIMBLE_JOBS, default 8) with retries and a total progress bar,
  # parallel mod checks, no multi-screen debug dumps.
  patches = [ ./parallel-downloads.patch ];

  # repo_url needs a trailing slash for mod paths ("{repo_url}{mod}/mod.srf"),
  # which made repo.json "//repo.json" (404 on S3-style hosts).
  # Server address may be a hostname, not only an IP (repo.json failed to parse).
  postPatch = ''
    substituteInPlace src/commands/sync.rs \
      --replace-fail '"{repo_url}/repo.json"' '"{repo_url}repo.json"'
    substituteInPlace src/repository.rs \
      --replace-fail 'address: IpAddr,' 'address: String,' \
      --replace-fail 'use std::{fmt::Display, net::IpAddr, str::FromStr};' 'use std::{fmt::Display, str::FromStr};'
  '';

  meta = {
    description = "Swifty-compatible Arma 3 mod manager";
    homepage = "https://github.com/vitorhnn/nimble";
    license = lib.licenses.gpl3Plus;
    mainProgram = "nimble";
  };
}
