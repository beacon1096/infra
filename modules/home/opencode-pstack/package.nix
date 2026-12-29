{ lib, buildNpmPackage, fetchFromGitHub }:
buildNpmPackage rec {
  pname = "opencode-pstack";
  version = "0.15.51-unstable-2026-12-10";

  src = fetchFromGitHub {
    owner = "pstack-ports";
    repo = "opencode-pstack";
    rev = "8b300b2f5880264805cd238f6f0add33b2456ac2";
    hash = "sha256-nLL1Dg+IagwZNILXLAJtkMBUdbGjDpv9+iPZSVAY7sM=";
  };

  postPatch = ''
    cp ${./package-lock.json} package-lock.json
  '';

  npmDepsHash = "sha256-wj5Mik0WjJCTcmGgeIf1Jvxh2UUX0yO+CwwHb2PU76c=";
  npmInstallFlags = [ "--omit=dev" ];
  dontNpmBuild = true;

  meta = {
    description = "OpenCode plugin port of Cursor pstack skills and subagents";
    homepage = "https://github.com/pstack-ports/opencode-pstack";
    license = lib.licenses.mit;
  };
}
