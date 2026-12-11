# TPM2 support for hosts that use ssh-tpm-agent.
{ pkgs, ... }:

{
  security.tpm2 = {
    enable = true;
    abrmd.enable = true;
    applyUdevRules = true;
  };

  environment.systemPackages = with pkgs; [
    tpm2-tools
    tpm2-tss
    ssh-tpm-agent
    tpm2-abrmd
    clevis
    jose
  ];

  environment.sessionVariables.TPM2TOOLS_TCTI = "tabrmd";

  boot.kernelParams = [ "tpm_tis.interrupts=0" ];
  security.protectKernelImage = true;
  # Keep module loading enabled for TPM drivers.
  security.lockKernelModules = false;
}
