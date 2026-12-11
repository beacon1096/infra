{ lib, SECRET_DOMAIN_01, ... }:

{
  programs.git.settings.user = {
    name = lib.mkForce "Technician";
    email = lib.mkForce "Technician.Clerks@${SECRET_DOMAIN_01}";
  };
}
