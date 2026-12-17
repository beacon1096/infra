{ inputs, ... }:

let
  infra = inputs.infra or inputs.self;
  modelDir = "/opt/strata/models/qwen4-35b-a3b-gsq-iq3_xxs";
in
{
  imports = [
    ../../../../modules/nixos/strata-inference.nix
  ];

  # Path A A2-kv64k (10/10 gates PASS on NUC11 TITAN RTX 24 GiB, PCIe Gen3 x16).
  # Stop strata-inference.service when starting local games; strata-tailnet-proxy
  # stops with it so LiteLLM fails over to NUC9.
  services.strataInference = {
    enable = true;
    package = infra.packages.x86_64-linux.strata-engine;
    description = "Strata Qwen4-35B-A3B GSQ-RCO-IQ3_XXS (A2-kv64k, NUC11 TITAN RTX)";
    modelName = "qwen4-35b-a3b-gsq-iq3_xxs";
    packDir = "${modelDir}/pack";
    trunkFile = "${modelDir}/trunk.gguf";
    mtpDir = "${modelDir}/mtp-rt";
    pleFile = "/opt/strata/weights/qwen4-35b-a3b/engram-IQ4_NL.gguf";
    expertProfileFile = "/opt/strata/derived/expert-profile-qwen4.bin";
    maxContext = 262144;
    allowedHosts = [
      "strata-inference.ai.svc.cluster.local"
    ];
    memoryHigh = "40G";
    memoryMax = "44G";
    extraArgs = [
      "--ple-io"
      "ram"
      "--prefill"
      "4096"
      "--kv"
      "int8"
      "--kv-resident"
      "65536"
      "--no-prefill-borrow"
      "--expert-cache"
      "10240"
      "--conversation-cache-mib"
      "1024"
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
