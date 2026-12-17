{ inputs, ... }:

let
  infra = inputs.infra or inputs.self;
  modelDir = "/opt/strata/models/qwen4-35b-a3b-gsq-iq3_xxs";
in
{
  imports = [
    ../../../modules/nixos/strata-inference.nix
  ];

  # Verified ST-5 dual-slot config (10/10 gates PASS on NUC9 RTX A2000 12GB ECC).
  # --ple-io ram is mandatory to avoid write/read amplification on the Ti600 QLC NVMe.
  services.strataInference = {
    enable = true;
    package = infra.packages.x86_64-linux.strata-engine;
    description = "Strata Qwen4-35B-A3B GSQ-RCO-IQ3_XXS (ST-5 dual-slot, NUC9 RTX A2000 12GB ECC)";
    modelName = "qwen4-35b-a3b-gsq-iq3_xxs";
    packDir = "${modelDir}/pack";
    trunkFile = "${modelDir}/trunk.gguf";
    mtpDir = "${modelDir}/mtp-rt";
    pleFile = "/opt/strata/weights/qwen4-35b-a3b/engram-IQ4_NL.gguf";
    expertProfileFile = "/opt/strata/derived/expert-profile-qwen4.bin";
    maxContext = 262144;
    allowedHosts = [
      "strata-nuc9.ai.svc.cluster.local"
    ];
    memoryHigh = "48G";
    memoryMax = "54G";
    extraArgs = [
      "--ple-io"
      "ram"
      "--prefill"
      "auto"
      "--kv"
      "q4_0"
      "--kv-resident"
      "20480"
      "--expert-cache"
      "auto"
      "--conversation-cache-mib"
      "4096"
      "--conversation-cache-min-tokens"
      "1024"
      "--spec"
      "2"
      "--batch"
      "2"
      "--batch-mtp"
    ];
  };
}
