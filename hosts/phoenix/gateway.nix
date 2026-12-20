{ config, lib, pkgs, inputs, userConfig, ... }:
{
  # gw: single Rust binary; accounts live in /var/lib/llm-gateway.
  services.llm-gateway = {
    enable     = true;
    # Built from the input's own nixpkgs pin so the hash matches the CI-built cache.
    package    = inputs.llm-gateway.packages.${pkgs.stdenv.hostPlatform.system}.default;
    apiKeyFile = "/var/lib/llm-gateway/api-key";
    port       = 10204;
    settings = {
      default_provider = "openai";
      models = {
        # Only providers without a listing endpoint in gw/src/discover.rs.
        openai = [ "gpt-6-luna" "gpt-6.1-sol" "gpt-6.2-sol" "gpt-6.3-astra" ];
        opencode = [ "beam-free" "big-pickle" "deepseek-v4.1-flash-free" "glm-5.3-flash-free" "longcat-2.5-preview-free" "mimo-v2.6-flash-free" "nemotron-3-ultra-free" "nemotron-3.5-lightning-free" "nemotron-3.5-super-vl-free" "space-bunny-free" ];
        kiro = [ "kiro-auto" "gpt-5.6-sol" "gpt-5.6-terra" "gpt-5.6-luna" "gpt-6-sol" "gpt-6-luna" "gpt-6.1-sol" "claude-sonnet-5.5" "claude-sonnet-5" "claude-opus-5.5" "claude-opus-5" "claude-opus-4.8" "claude-opus-4.7" "claude-opus-4.6" "claude-opus-4.5" "claude-sonnet-4.6" "claude-sonnet-4.5" "claude-sonnet-4.0" "claude-haiku-4.5" "deepseek-3.2" "minimax-m2.5" "minimax-m2.1" "glm-5" "qwen3-coder-next" ];
      };
      combos = {
        failover = {
          strategy = "failover";
          targets = [
            { provider = "openai"; model = "gpt-6-luna"; }
            { provider = "anthropic"; model = "claude-haiku-4-5"; }
            { provider = "kiro"; model = "claude-haiku-4.5"; }
            { provider = "command-code"; model = "deepseek/deepseek-v4.1-flash"; }
            { provider = "opencode"; model = "deepseek-v4.1-flash-free"; }
          ];
        };
        free = {
          strategy = "failover";
          targets = [
            { provider = "opencode"; model = "deepseek-v4.1-flash-free"; }
            { provider = "command-code"; model = "recursive/flint-v1.0:free"; }
            { provider = "opencode"; model = "mimo-v2.6-flash-free"; }
          ];
        };
        cheap = {
          strategy = "cheapest";
          targets = [
            { provider = "opencode"; model = "deepseek-v4.1-flash-free"; }
            { provider = "command-code"; model = "recursive/flint-v1.0:free"; }
            { provider = "opencode"; model = "mimo-v2.6-flash-free"; }
          ];
        };
        quota = {
          strategy = "quota_aware";
          targets = [
            { provider = "anthropic"; model = "claude-haiku-4-5"; }
            { provider = "kiro"; model = "claude-haiku-4.5"; }
          ];
        };
        smart = {
          strategy = "failover";
          targets = [
            { provider = "anthropic"; model = "claude-sonnet-5-5"; }
            { provider = "openai"; model = "gpt-6.1-sol"; }
            { provider = "kiro"; model = "claude-sonnet-5.5"; }
          ];
        };
      };
    };
  };

  environment.systemPackages = [
    config.services.llm-gateway.package
    pkgs.bun
  ];

  services.nginx.virtualHosts = {
    # Disable unused labs vhost from website.nix (only blog + llm are active).
    "labs.${userConfig.user.domain}" = lib.mkForce { };

    "llm.${userConfig.user.domain}" = {
      enableACME = userConfig.services.website.https;
      forceSSL   = userConfig.services.website.https;
      # Allow pi's session_id header (underscore) through to gw.
      extraConfig = ''
        underscores_in_headers on;
      '';
      locations."/" = {
        proxyPass       = "http://127.0.0.1:${toString config.services.llm-gateway.port}";
        proxyWebsockets = true;
        # Tailnet and local clients only; ACME challenges keep their own public location.
        extraConfig = ''
          allow 127.0.0.1;
          allow ::1;
          allow 100.64.0.0/10;
          allow fd7a:115c:a1e0::/48;
          deny all;
          proxy_buffering off;
          proxy_read_timeout 600s;
          client_max_body_size 32m;
        '';
      };
    };
  };
}
