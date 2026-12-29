{ lib }:

let
  textModel = name: context: output: {
    inherit name;
    limit = { inherit context output; };
    modalities = {
      input = [ "text" ];
      output = [ "text" ];
    };
  };
  visionTextModel = name: context: output: {
    inherit name;
    limit = { inherit context output; };
    modalities = {
      input = [
        "text"
        "image"
      ];
      output = [ "text" ];
    };
  };
  reasoningTextModel =
    name: context: output:
    (textModel name context output) // { reasoning = true; };
  reasoningVisionTextModel =
    name: context: output:
    (visionTextModel name context output) // { reasoning = true; };
  museGlimmerModel =
    name:
    (reasoningVisionTextModel name 262144 32768)
    // {
      options.reasoningEffort = "medium";
      variants = {
        low = { reasoningEffort = "low"; };
        medium = { reasoningEffort = "medium"; };
        high = { reasoningEffort = "high"; };
        xhigh = { reasoningEffort = "xhigh"; };
      };
    };
  qwen4ReasoningTextModel =
    name:
    (reasoningTextModel name 262144 32768)
    // {
      options.reasoningEffort = "low";
      variants = {
        none = { reasoningEffort = "none"; };
        low = { reasoningEffort = "low"; };
        medium = { reasoningEffort = "medium"; };
        high = { reasoningEffort = "high"; };
        xhigh = { reasoningEffort = "xhigh"; };
      };
    };
  beacoworksModels = {
    "dashscope/qwen3.7-max" = reasoningTextModel "Qwen3.7 Max" 1000000 65536;
    "dashscope/qwen3.6-flash" = reasoningTextModel "Qwen3.6 Flash" 1000000 1000000;
    "deepseek/deepseek-v4-flash" = textModel "DeepSeek V4 Flash" 1048576 393216;
    "deepseek/deepseek-v4-pro" = textModel "DeepSeek V4 Pro" 1048576 393216;
    "minimax/MiniMax-M3" = reasoningVisionTextModel "MiniMax M3" 1000000 512000;
    "moonshot/kimi-k2.6" = reasoningVisionTextModel "Kimi K2.6" 262144 262144;
    "moonshot/kimi-k2.7-code" = reasoningVisionTextModel "Kimi K2.7 Code" 262144 32768;
    "thor/qwen3.8-27b" = reasoningVisionTextModel "Thor Qwen3.8 27B" 262144 65536 // {
      options = {
        reasoningEffort = "medium";
        chat_template_kwargs = {
          enable_thinking = true;
          reasoning_effort = "medium";
          preserve_thinking = true;
        };
      };
      variants = {
        none = {
          reasoningEffort = "none";
          chat_template_kwargs.enable_thinking = false;
        };
        low = {
          reasoningEffort = "low";
          chat_template_kwargs = {
            enable_thinking = true;
            reasoning_effort = "low";
            preserve_thinking = true;
          };
        };
        medium = {
          reasoningEffort = "medium";
          chat_template_kwargs = {
            enable_thinking = true;
            reasoning_effort = "medium";
            preserve_thinking = true;
          };
        };
        high = {
          reasoningEffort = "high";
          chat_template_kwargs = {
            enable_thinking = true;
            reasoning_effort = "xhigh";
            preserve_thinking = true;
          };
        };
        xhigh = {
          reasoningEffort = "xhigh";
          chat_template_kwargs = {
            enable_thinking = true;
            reasoning_effort = "xhigh";
            preserve_thinking = true;
          };
        };
      };
    };
    "thor/qwen3.8-flash-next" = reasoningVisionTextModel "Thor Qwen3.8 Flash Next" 262144 32768;
    "thor/muse-glimmer-1.5-30b" = museGlimmerModel "Thor Muse-Glimmer 1.5 30B";
    "thor/muse-glimmer-1.5-30b-uncensored" = museGlimmerModel "Thor Muse-Glimmer 1.5 30B Uncensored";
    "strata/qwen4-35b-a3b" = qwen4ReasoningTextModel "Strata Qwen4 35B A3B (Auto NUC11 -> NUC9)";
    "nuc11/qwen4-35b-a3b" = qwen4ReasoningTextModel "NUC11 Qwen4 35B A3B (TITAN RTX)";
    "nuc9/qwen4-35b-a3b" = qwen4ReasoningTextModel "NUC9 Qwen4 35B A3B (RTX A2000 12GB)";
    "strata/qwen3.8-flash-next" = reasoningTextModel "Strata Qwen3.8 Flash Next SC117 IQ3 Low" 131072 4096 // {
      options.reasoningEffort = "low";
      variants = {
        none = { reasoningEffort = "none"; };
        low = { reasoningEffort = "low"; };
        medium = { reasoningEffort = "medium"; };
        high = { reasoningEffort = "high"; };
        xhigh = { reasoningEffort = "xhigh"; };
      };
    };
    "xiaomi_mimo/mimo-v2.5" = reasoningVisionTextModel "MiMo V2.5" 1048576 131072;
    "xiaomi_mimo/mimo-v2.5-pro" = reasoningTextModel "MiMo V2.5 Pro" 1048576 131072;
    "zai/glm-5.2" = reasoningTextModel "GLM-5.2" 1048576 131072;
    "lcai/qwen-3.8-27b-uncensored" = reasoningTextModel "Qwen3.8 27B Uncensored" 512000 65536;
    "lcai/qwen-3.8-flash-next-uncensored" = reasoningTextModel "Qwen3.8 Flash Next Uncensored" 256000 65536;
    "thor/qwen3.8-auto" = reasoningTextModel "Thor Qwen3.8 Auto" 256000 65536;
  };
  # Pi sends explicit chat-template kwargs; keep effort levels distinct and map
  # off to enable_thinking=false for the shared Qwen3.8 template.
  qwen38PiCompat = {
    thinkingLevelMap = {
      minimal = "low";
      low = "low";
      medium = "medium";
      high = "xhigh";
      xhigh = "xhigh";
      max = "xhigh";
    };
    compat = {
      thinkingFormat = "chat-template";
      chatTemplateKwargs = {
        enable_thinking = { "$var" = "thinking.enabled"; };
        reasoning_effort = { "$var" = "thinking.effort"; omitWhenOff = true; };
        preserve_thinking = true;
      };
    };
  };
  qwen4PiCompat = {
    thinkingLevelMap = {
      minimal = "low";
      low = "low";
      medium = "medium";
      high = "high";
      xhigh = "xhigh";
      max = "xhigh";
    };
    compat = {
      thinkingFormat = "chat-template";
      chatTemplateKwargs = {
        enable_thinking = { "$var" = "thinking.enabled"; };
        reasoning_effort = { "$var" = "thinking.effort"; omitWhenOff = true; };
      };
    };
  };
  museGlimmerPiCompat = qwen4PiCompat // {
    compat = qwen4PiCompat.compat // {
      sendSessionAffinityHeaders = true;
    };
  };
  piModelCompat = {
    "thor/qwen3.8-27b" = qwen38PiCompat;
    "thor/qwen3.8-flash-next" = qwen38PiCompat;
    "thor/muse-glimmer-1.5-30b" = museGlimmerPiCompat;
    "thor/muse-glimmer-1.5-30b-uncensored" = museGlimmerPiCompat;
    "strata/qwen3.8-flash-next" = qwen38PiCompat;
    "strata/qwen4-35b-a3b" = qwen4PiCompat;
    "nuc11/qwen4-35b-a3b" = qwen4PiCompat;
    "nuc9/qwen4-35b-a3b" = qwen4PiCompat;
  };
  piModels = lib.mapAttrs (id: model: model // (piModelCompat.${id} or { })) beacoworksModels;
in
{
  inherit beacoworksModels piModels;
}
