{
  fetchurl,
  lib,
  stdenvNoCC,
}:

# multica CLI pinned to the Wanxiang server/chart version
# (wanxiang/kubernetes/apps/development/multica/app/ocirepository.yaml).
# Upstream ships static CGO_ENABLED=0 release binaries for all four fleet
# platforms, avoiding nixpkgs-unstable lag behind server features like `doc`.
let
  version = "0.17.3";
  targets = {
    x86_64-linux = {
      platform = "linux-amd64";
      hash = "sha256-h892vvb9gdq0Q0Iy5BScl1NeU/Mj4bGwHZQoZLoBsDo=";
    };
    aarch64-linux = {
      platform = "linux-arm64";
      hash = "sha256-tlWma83j3kbD5KAh9BleikaqfaoF7I7+A/4veAHWm+4=";
    };
    x86_64-darwin = {
      platform = "darwin-amd64";
      hash = "sha256-s9LVDAGCqmNvaz13FUDy1ARqn1eWJcf2KS+OeAzBDGA=";
    };
    aarch64-darwin = {
      platform = "darwin-arm64";
      hash = "sha256-bqejfKkC0n6HaFncfcLG6yEHVfTHW6hVoWqmUm8+I8g=";
    };
  };
  target =
    targets.${stdenvNoCC.hostPlatform.system}
      or (throw "multica-cli: unsupported platform ${stdenvNoCC.hostPlatform.system}");
in
stdenvNoCC.mkDerivation {
  pname = "multica-cli";
  inherit version;

  src = fetchurl {
    url = "https://github.com/multica-ai/multica/releases/download/v${version}/multica-cli-${version}-${target.platform}.tar.gz";
    inherit (target) hash;
  };

  sourceRoot = ".";

  installPhase = ''
    runHook preInstall
    install -Dm0755 multica $out/bin/multica
    runHook postInstall
  '';

  meta = {
    description = "CLI and daemon for Multica, pinned to the Wanxiang server version";
    homepage = "https://github.com/multica-ai/multica";
    license = lib.licenses.asl20;
    mainProgram = "multica";
    platforms = builtins.attrNames targets;
  };
}
