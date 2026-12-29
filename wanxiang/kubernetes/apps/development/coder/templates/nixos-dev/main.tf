terraform {
  required_providers {
    coder = {
      source = "coder/coder"
    }
    kubernetes = {
      source = "hashicorp/kubernetes"
    }
  }
}

variable "namespace" {
  type    = string
  default = "development"
}

variable "image" {
  type = string
  # Same NixOS image as the coding-agent template, published by infra-private
  # CI to the Forgejo registry (nodes can't pull the plain-HTTP zot LB). It bakes
  # code-server (nix-native, patchelf'd) plus nix-ld for foreign binaries.
  #
  # Pinned to a digest published by infra-private. Spegel serves
  # cached tag->digest mappings peer-to-peer, so a moving `:latest` can resolve
  # stale cluster-wide; the digest lands deterministically.
  default = "forgejo.beaco.works/infrastructure/nix-fleet/coding-agent@sha256:012166432e661673292a3f81423f0fc053c305905f43f1ef500d7ea5648f083d"
}

variable "home_disk_size" {
  type    = string
  default = "50Gi"
}

variable "agent_secret_name" {
  type    = string
  default = "coder-workspace-agent"
}

variable "git_ssh_secret_name" {
  type    = string
  default = "coder-workspace-git-ssh"
}

variable "infra_workspace_id" {
  type    = string
  default = ""
}

variable "cpu_request" {
  type    = string
  default = "500m"
}

variable "memory_request" {
  type    = string
  default = "2Gi"
}

variable "memory_limit" {
  type    = string
  default = "8Gi"
}

data "coder_workspace" "me" {}

data "coder_workspace_owner" "me" {}

locals {
  workspace_slug  = lower(replace(data.coder_workspace.me.name, "/[^a-zA-Z0-9-]/", "-"))
  owner_slug      = lower(replace(data.coder_workspace_owner.me.name, "/[^a-zA-Z0-9-]/", "-"))
  app             = "coder-${local.owner_slug}-${local.workspace_slug}"
  infra_workspace = var.infra_workspace_id != "" && data.coder_workspace.me.id == var.infra_workspace_id
  # `infra-maintainer` is a human space sharing the beacon1096 identity. It gets
  # a dedicated secret (with a Forgejo PAT) so other nixos-dev workspaces do not
  # inherit the human token. See docs/agentic/workflow/infra-ops/forgejo-service-accounts.md.
  agent_secret = (data.coder_workspace_owner.me.name == "beacon1096" && data.coder_workspace.me.name == "infra-maintainer") ? "coder-workspace-infra-maintainer" : var.agent_secret_name
  # The image's Home Manager profile bin — where code-server and the rest of
  # the toolchain live. The entrypoint already puts this on PATH, but the
  # startup script prepends it defensively in case the agent resets PATH.
  hm_bin = "/home/coder/.local/state/nix/profiles/home-manager/home-path/bin"
}

resource "coder_agent" "main" {
  arch = "amd64"
  os   = "linux"
  dir  = "/home/coder/workspace"

  env = merge({
    AGENT_ROLE          = "copilot"
    CODER_WORKSPACE_DIR = "/home/coder/workspace"
    GIT_SSH_COMMAND     = "ssh -F /home/coder/.ssh/config -i /home/coder/.ssh/runtime/id_ed25519 -o UserKnownHostsFile=/home/coder/.ssh/known_hosts -o StrictHostKeyChecking=yes"
    }, local.infra_workspace ? {
    KUBECONFIG        = "/run/coder-infra/kubeconfig"
    SOPS_AGE_KEY_FILE = "/run/coder-infra/sops-age-keys"
    TALOSCONFIG       = "/run/coder-infra/talosconfig"
  } : {})

  startup_script = <<-EOT
    set -e
    export PATH="${local.hm_bin}:$PATH"
    mkdir -p /home/coder/workspace

    install_secret() {
      source="/run/coder-agent-secrets/$1"
      target="$2"
      if [ -f "$source" ]; then
        install -D -m 0600 "$source" "$target"
      fi
    }

    install_secret CLAUDE_CREDENTIALS_JSON /home/coder/.claude/.credentials.json
    install_secret CODEX_AUTH_JSON /home/coder/.codex/auth.json
    install_secret OPENCODE_AUTH_JSON /home/coder/.local/share/opencode/auth.json
    install_secret GH_HOSTS_YML /home/coder/.config/gh/hosts.yml
    install_secret FORGEJO_GIT_CREDENTIALS /home/coder/.config/git/credentials
    git config --global credential.https://forgejo.beaco.works.helper 'store --file /home/coder/.config/git/credentials'

    # Token-based Forgejo auth for `tea` (never OAuth: a shared built-in client
    # id cannot survive Forgejo's refresh-token replay protection across hosts).
    if [ -s /run/coder-agent-secrets/FORGEJO_API_TOKEN ] && command -v tea >/dev/null 2>&1; then
      tea login delete forgejo >/dev/null 2>&1 || true
      if ! GITEA_SERVER_TOKEN="$(cat /run/coder-agent-secrets/FORGEJO_API_TOKEN)" \
        tea login add --name forgejo --url https://forgejo.beaco.works --no-version-check; then
        echo "tea Forgejo login failed" >&2
      fi
    fi

    if [ -f /run/coder-git-ssh/id_ed25519 ]; then
      install -d -m 0700 /home/coder/.ssh/runtime
      install -m 0600 /run/coder-git-ssh/id_ed25519 /home/coder/.ssh/runtime/id_ed25519
      if [ -f /run/coder-git-ssh/id_ed25519.pub ]; then
        install -m 0644 /run/coder-git-ssh/id_ed25519.pub /home/coder/.ssh/runtime/id_ed25519.pub
      else
        ssh-keygen -y -f /home/coder/.ssh/runtime/id_ed25519 > /home/coder/.ssh/runtime/id_ed25519.pub
        chmod 0644 /home/coder/.ssh/runtime/id_ed25519.pub
      fi
    fi

    mkdir -p /home/coder/.agents/docs
    cat > /home/coder/.agents/docs/runtime.md <<EOF
    # Coder Workspace Runtime

    - Workspace: \`${data.coder_workspace.me.name}\` (owner: \`${data.coder_workspace_owner.me.name}\`)
    - Role: \`copilot\`
    - Forgejo tea token mounted: \`$([ -s /run/coder-agent-secrets/FORGEJO_API_TOKEN ] && echo yes || echo no)\`
    - GitHub gh hosts mounted: \`$([ -f /home/coder/.config/gh/hosts.yml ] && echo yes || echo no)\`
    - KUBECONFIG mounted: \`$([ -f /run/coder-infra/kubeconfig ] && echo /run/coder-infra/kubeconfig || echo no)\`
    - TALOSCONFIG mounted: \`$([ -f /run/coder-infra/talosconfig ] && echo /run/coder-infra/talosconfig || echo no)\`
    - SOPS_AGE_KEY_FILE mounted: \`$([ -f /run/coder-infra/sops-age-keys ] && echo /run/coder-infra/sops-age-keys || echo no)\`
    - Git user: \`$(git config --get user.name || true)\` <\`$(git config --get user.email || true)\`>
    EOF

    # code-server (nix-native). --auth none: Coder fronts auth + TLS.
    code-server \
      --auth none \
      --bind-addr 127.0.0.1:13337 \
      --disable-telemetry \
      /home/coder/workspace \
      >/home/coder/.code-server.log 2>&1 &
  EOT
}

resource "coder_app" "code-server" {
  agent_id     = coder_agent.main.id
  slug         = "code-server"
  display_name = "code-server"
  icon         = "/icon/code.svg"
  url          = "http://localhost:13337/?folder=/home/coder/workspace"
  subdomain    = false
  share        = "owner"

  healthcheck {
    url       = "http://localhost:13337/healthz"
    interval  = 5
    threshold = 6
  }
}

resource "kubernetes_persistent_volume_claim" "home" {
  metadata {
    name      = "${local.app}-home"
    namespace = var.namespace
    labels = {
      "app.kubernetes.io/name"       = "coder-workspace"
      "app.kubernetes.io/instance"   = local.app
      "coder.com/workspace-id"       = data.coder_workspace.me.id
      "coder.com/workspace-owner-id" = data.coder_workspace_owner.me.id
    }
  }

  spec {
    access_modes = ["ReadWriteOnce"]
    # Redundant (3-replica) Longhorn for the persistent home — code and data
    # live here. Only affects NEW workspaces; storageClassName is immutable
    # on an existing PVC.
    storage_class_name = "longhorn-r3"
    resources {
      requests = {
        storage = var.home_disk_size
      }
    }
  }

  wait_until_bound = false
}

resource "kubernetes_pod" "workspace" {
  count = data.coder_workspace.me.start_count

  metadata {
    name      = local.app
    namespace = var.namespace
    labels = {
      "app.kubernetes.io/name"       = "coder-workspace"
      "app.kubernetes.io/instance"   = local.app
      "coder.com/workspace-id"       = data.coder_workspace.me.id
      "coder.com/workspace-owner-id" = data.coder_workspace_owner.me.id
    }
  }

  spec {
    restart_policy = "Always"

    container {
      name              = "dev"
      image             = var.image
      image_pull_policy = "Always"
      args              = ["/bin/coder-agent", "agent"]

      env {
        name  = "AGENT_ROLE"
        value = "copilot"
      }

      env {
        name  = "CODER_AGENT_TOKEN"
        value = coder_agent.main.token
      }

      env {
        name  = "CODER_AGENT_AUTH"
        value = "token"
      }

      env {
        name  = "CODER_AGENT_URL"
        value = "https://code.beaco.works/"
      }

      env {
        name  = "CODER_WORKSPACE_DIR"
        value = "/home/coder/workspace"
      }

      env {
        name  = "TS_HOSTNAME"
        value = trim(substr(local.app, 0, 63), "-")
      }

      dynamic "env" {
        for_each = local.infra_workspace ? {
          KUBECONFIG        = "/run/coder-infra/kubeconfig"
          SOPS_AGE_KEY_FILE = "/run/coder-infra/sops-age-keys"
          TALOSCONFIG       = "/run/coder-infra/talosconfig"
        } : {}
        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = local.agent_secret == "" ? [] : [local.agent_secret]
        content {
          name = "TS_AUTHKEY"
          value_from {
            secret_key_ref {
              name     = env.value
              key      = "TS_AUTHKEY"
              optional = false
            }
          }
        }
      }

      # Pi and OpenCode resolve their model endpoint from these two variables
      # in workspace images (no sops secrets inside the container). Without
      # them Pi registers no litellm provider at all and OpenCode gets an
      # empty baseURL. Mirrors the coding-agent template.
      env {
        name  = "BEACOWORKS_MODELS_API_BASE"
        value = "http://litellm.ai.svc.cluster.local:4000/v1"
      }

      dynamic "env" {
        for_each = local.agent_secret == "" ? [] : [
          "BEACOWORKS_MODELS_API_KEY",
          "TAVILY_API_KEY",
        ]
        content {
          name = env.value
          value_from {
            secret_key_ref {
              name = local.agent_secret
              key  = env.value
            }
          }
        }
      }

      # Token-based Forgejo auth for `tea`; optional so secrets without the key
      # still schedule. Pairs with the startup-script login below.
      dynamic "env" {
        for_each = local.agent_secret == "" ? [] : [local.agent_secret]
        content {
          name = "FORGEJO_API_TOKEN"
          value_from {
            secret_key_ref {
              name     = env.value
              key      = "FORGEJO_API_TOKEN"
              optional = true
            }
          }
        }
      }

      resources {
        requests = {
          cpu    = var.cpu_request
          memory = var.memory_request
        }
        limits = {
          memory = var.memory_limit
        }
      }

      volume_mount {
        name       = "home"
        mount_path = "/home/coder"
      }

      volume_mount {
        name       = "ssh-home"
        mount_path = "/home/coder/.ssh/runtime"
      }

      dynamic "volume_mount" {
        for_each = var.git_ssh_secret_name == "" ? [] : [var.git_ssh_secret_name]
        content {
          name       = "git-ssh-secret"
          mount_path = "/run/coder-git-ssh"
          read_only  = true
        }
      }

      dynamic "volume_mount" {
        for_each = local.agent_secret == "" ? [] : [local.agent_secret]
        content {
          name       = "agent-secrets"
          mount_path = "/run/coder-agent-secrets"
          read_only  = true
        }
      }

      dynamic "volume_mount" {
        for_each = local.infra_workspace ? ["coder-workspace-infra"] : []
        content {
          name       = "infra-secrets"
          mount_path = "/run/coder-infra"
          read_only  = true
        }
      }
    }

    volume {
      name = "home"
      persistent_volume_claim {
        claim_name = kubernetes_persistent_volume_claim.home.metadata[0].name
      }
    }

    volume {
      name = "ssh-home"
      empty_dir {}
    }

    dynamic "volume" {
      for_each = var.git_ssh_secret_name == "" ? [] : [var.git_ssh_secret_name]
      content {
        name = "git-ssh-secret"
        secret {
          secret_name = volume.value
        }
      }
    }

    dynamic "volume" {
      for_each = local.agent_secret == "" ? [] : [local.agent_secret]
      content {
        name = "agent-secrets"
        secret {
          secret_name = volume.value
        }
      }
    }

    dynamic "volume" {
      for_each = local.infra_workspace ? ["coder-workspace-infra"] : []
      content {
        name = "infra-secrets"
        secret {
          secret_name = volume.value
        }
      }
    }
  }
}
