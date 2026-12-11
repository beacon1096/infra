{ lib, SECRET_DOMAIN_01, ... }:

{
  programs.git.settings.user = {
    name = lib.mkForce "Secretary";
    email = lib.mkForce "Secretary.Clerks@${SECRET_DOMAIN_01}";
  };
}
