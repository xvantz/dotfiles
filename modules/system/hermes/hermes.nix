{
  pkgs,
  config,
  lib,
  inputs,
  ...
}: let
  versions = import ../../../versions.nix;
in {
  sops.secrets.hermes_env = {
    owner = "xvantz";
    restartUnits = ["hermes-agent.service"];
  };

  sops.secrets.forgejo_env = {
    owner = "xvantz";
    restartUnits = ["hermes-agent.service"];
  };

  sops.secrets.work_env = {
    owner = "xvantz";
    restartUnits = ["hermes-agent.service"];
  };

  services.hermes-agent = {
    enable = true;
    addToSystemPackages = true;
    workingDirectory = "/data/.hermes";
    # Run the service as xvantz (uid 1000) instead of the module's system user
    # (hermes, uid 992). The container is written to run as HERMES_UID=1000 so
    # state files stay owned by the interactive user; the 1.0.8 activation now
    # chmods state dirs as the service user, which only works when both uid+s
    # are the same. createUser=false: xvantz is declared as a normal user elsewhere.
    user = "xvantz";
    group = "users";
    createUser = false;

    package = inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
      version = versions.hermes;
    };

    container = {
      enable = true;
      backend = "podman";
      image = "docker.io/library/ubuntu:26.04";
      hostUsers = ["xvantz"];
      extraOptions = [
        "--shm-size"
        "512m"
        # HERMES_UID/HERMES_GID are NOT set here: the module passes them from
        # `id -u hermes` / `id -g hermes`, and a hardcoded 1000 (= xvantz) made
        # the container write state as the wrong user. The 1.0.8 activation
        # now chmods state dirs as the service user, so the mismatch broke it.
        "--env"
        "GIT_ASKPASS=${pkgs.writeShellScript "git-askpass" "echo $FORGEJO_TOKEN"}"
        "--env"
        "SEARXNG_URL=http://localhost:8888"
        "--env"
        "FIRECRAWL_API_URL=http://localhost:8889"
        "--env"
        "PATH=${pkgs.lib.makeBinPath config.services.hermes-agent.extraPackages}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
        "--env"
        "PYTHONPATH=${pkgs.lib.makeSearchPath pkgs.python312.sitePackages (pkgs.python312.pkgs.requiredPythonModules (with pkgs.python312Packages; [
          razdel
          pymorphy3
        ]))}"
        "--env"
        "CONTAINER_HOST=unix:///run/podman/podman.sock"
        "--env"
        "DOCKER_HOST=unix:///run/podman/podman.sock"
        "--env"
        "KUBECONFIG=/etc/kube/config:/etc/kube/xvantz.kubeconfig"
        "--env"
        "GITLAB_HOST=gitlab.quasara.tech"
      ];
    };

    extraDependencyGroups = ["messaging" "voice" "edge-tts" "firecrawl"];
    extraPackages = with pkgs; [
      (writeShellScriptBin "docker" ''
        # docker CLI over the podman socket; `docker compose` resolves via a plugin symlink
        export DOCKER_CONFIG="''${DOCKER_CONFIG:-/data/.hermes/.docker}"
        if [ ! -e "$DOCKER_CONFIG/cli-plugins/docker-compose" ]; then
          mkdir -p "$DOCKER_CONFIG/cli-plugins"
          ln -sfn ${docker-compose}/bin/docker-compose "$DOCKER_CONFIG/cli-plugins/docker-compose"
        fi
        exec ${docker-client}/bin/docker "$@"
      '')
      docker-client
      docker-compose
      glab
      go zig bun buf golangci-lint gitea-mcp-server gopls typescript-language-server pyright rust-analyzer zls nixd svelte-language-server yaml-language-server bash-language-server lua-language-server terraform-ls dockerfile-language-server yt-dlp chromium podman podman-compose pnpm yarn-berry fontconfig dejavu_fonts nix kubectl kubernetes-helm uv xv-open-code-review
    ];

    documents = {
      "OBSIDIAN_MEMORY.md" = ''
        Hermes Agent persistent storage:
        - Memory: /brain/3. Resources/Hermes Agent/Memory.md
        - Skills: /brain/3. Resources/Hermes Agent/Skills/
      '';
      "SKILLS_ROUTING.md" = ''
        Before any task: call skills_list(), score candidates by name+description with 2-5 keywords (3 must have, 2 helps, 1 later, 0 skip). Load ONE primary via skill_view FIRST, before reading files or asking questions. Max 1 for simple tasks, 1 primary plus supports for multi-phase, stop when next action is clear. Explicit /name from user beats fuzzy match. Before skill_manage create: search first, if score>=2 patch existing skill, never create duplicate.
      '';
      "EVIDENCE.md" = ''
        Before acting: gather live evidence, never rely on training data alone. For binaries: check man, --help and installed version first, never give flags blind. For libraries and APIs: search web or repo docs for current behavior. For errors: read full output, reproduce, then fix.
      '';
      "CONTAINERS.md" = ''
        Runtime is podman: socket /run/podman/podman.sock (CONTAINER_HOST and DOCKER_HOST set). `docker` is a shim over that socket (docker-client 29) and `docker compose` works via a plugin symlink in $DOCKER_CONFIG - `docker compose ps|up|ls|logs|port` behave as on Docker Desktop, compose files need no changes. `podman` / `podman compose` exist too, but prefer the docker form: the team flow's rules are written for `docker compose`. glab is installed for GitLab MRs and pipelines; auth is a user token (`glab auth status --hostname gitlab.quasara.tech`).
      '';
    };

    settings = {
      model = {
        default = "deepseek-v4.1-flash";
        provider = "opencode-go";
        context_length = 1000000;
      };
      fallback_providers = [
      ];

      auxiliary.vision = {
        provider = "opencode-go";
        model = "deepseek-v4.1-flash";
      };

      # Cap the post-turn memory/skill review: it replays the whole conversation
      # on every provider request it makes, so 600k default let one review run
      # 3-6 passes over a 350k context. 200k keeps one pass and any writes it
      # makes, then stops the loop (checked between iterations).
      auxiliary.background_review = {
        enabled = true;
        max_input_tokens = 200000;
      };

      web = {
        backend = "searxng";
        search_backend = "searxng";
        extract_backend = "firecrawl";
      };

      browser = {
        cdp_url = "http://127.0.0.1:9222";
        executable_path = "${pkgs.chromium}/bin/chromium";
        allow_private_urls = true;
      };

      security.allow_private_urls = true;

      plugins = {
        enabled = ["disk-cleanup"];
      };

      messaging.discord.enabled = true;

      display = {
        compact = false;
        personality = "technical";
        resume_display = "full";
        busy_input_mode = "interrupt";
        tui_auto_resume_recent = false;
        bell_on_complete = false;
        show_reasoning = false;
        streaming = true;
        timestamps = false;
        final_response_markdown = "strip";
        persistent_output = true;
        persistent_output_max_lines = 200;
        inline_diffs = true;
        file_mutation_verifier = true;
        show_cost = true;
        skin = "default";
        language = "en";
        tui_status_indicator = "kaomoji";
        user_message_preview = {
          first_lines = 2;
          last_lines = 2;
        };
        interim_assistant_messages = true;
        tool_progress_command = true;
        tool_preview_length = 0;
        ephemeral_system_ttl = 0;
        platforms = {};
        copy_shortcut = "auto";
        tool_progress = "all";
        cleanup_progress = false;
        background_process_notifications = "all";
      };

      memory = {
        memory_enabled = true;
        user_profile_enabled = true;
      };

      toolsets = ["all"];

      skills = {
        # Single skill root: the private repository materialised into the store through a
        # flake input. Read-only on purpose - edits are commits, applying them is a rebuild.
        external_dirs = [
          "${inputs.skills.skills}"
        ];
      };

      discord = {
        require_mention = false;
        free_response_channels = "";
        allowed_channels = "";
        auto_thread = true;
        thread_require_mention = false;
        history_backfill = true;
        history_backfill_limit = 50;
        reactions = true;
        channel_prompts = {};
        dm_role_auth_guide = "";
        server_actions = "";
      };

      telegram = {
        require_mention = false;
        free_response_channels = "";
        allowed_channels = "";
        auto_thread = true;
        thread_require_mention = false;
        history_backfill = true;
        history_backfill_limit = 50;
        reactions = true;
        channel_prompts = {};
        dm_role_auth_guide = "";
        server_actions = "";
      };

      worktree = false;

      webapp = {
        enabled = true;
        host = "127.0.0.1";
        port = 9120;
      };

      dashboard = {};

      platform_toolsets = {
        cli = "hermes-cli";
        discord = "hermes-discord";
      };

      group_sessions_per_user = true;

      session_reset = {
        mode = "none";
      };

      lsp = {
        enabled = true;
        wait_mode = "document";
        wait_timeout = 5.0;
        install_strategy = "auto";
        servers = {};
      };

      approvals = {
        mode = "smart";
      };

      hooks_auto_accept = true;

      hooks.pre_tool_call = [
        {
          matcher = "^terminal$";
          command = "${pkgs.python3}/bin/python3 ${./hooks/kubectl-gate.py}";
          timeout = 5;
          fail_closed = true;
        }
      ];

      terminal = {
        backend = "local";
        cwd = ".";
      };

      compression = {
        enabled = true;
        threshold = 0.70;
        target_ratio = 0.40;
        # prepare_ahead defaults to true on v1.0.8+ but is broken there (#170975):
        # the prepared window is sized too early/small, the splice reclaims 1-5%
        # instead of ~25%, and after 3 failed attempts compression locks up
        # (attempts_exhausted) while the context keeps growing. Re-enable once fixed.
        prepare_ahead = false;
      };

      sessions = {
        auto_prune = true;
        retention_days = 90;
      };

      stt = {
        enabled = true;
        provider = "local";
        local = {
          model = "base";
        };
      };
    };

    environmentFiles = [config.sops.secrets.hermes_env.path config.sops.secrets.forgejo_env.path config.sops.secrets.pm_env.path config.sops.secrets.work_env.path];

    mcpServers = {
      filesystem-obsidian = {
        enabled = true;
        command = "${pkgs.nodejs}/bin/npx";
        args = ["-y" "@modelcontextprotocol/server-filesystem" "/brain"];
      };

      filesystem-projects = {
        enabled = true;
        command = "${pkgs.nodejs}/bin/npx";
        args = ["-y" "@modelcontextprotocol/server-filesystem" "/projects"];
      };

      filesystem-dotfiles = {
        enabled = true;
        command = "${pkgs.nodejs}/bin/npx";
        args = ["-y" "@modelcontextprotocol/server-filesystem" "/dotfiles"];
      };

      github = {
        enabled = true;
        command = "${pkgs.nodejs}/bin/npx";
        args = ["-y" "@modelcontextprotocol/server-github"];
        env.GITHUB_PERSONAL_ACCESS_TOKEN = "\${GITHUB_TOKEN}";
      };

      figma = {
        enabled = true;
        command = "${pkgs.nodejs}/bin/npx";
        args = ["-y" "figma-developer-mcp" "--stdio"];
        env.FIGMA_API_KEY = "\${FIGMA_API_KEY}";
      };

      forgejo = {
        enabled = true;
        command = "${pkgs.gitea-mcp-server}/bin/gitea-mcp";
        args = [
          "-t"
          "stdio"
          "-H"
          "https://git.827482.xyz"
          "-T"
          "\${FORGEJO_TOKEN}"
        ];
      };

      pm = {
        enabled = true;
        command = "${config.services.pm.package}/bin/pm-mcp";
        env.PM_API = "http://${config.services.pm.listenAddr}";
        env.PM_TOKEN = "\${PM_TOKEN}";
      };

      plane = {
        enabled = true;
        command = "${pkgs.uv}/bin/uvx";
        args = ["plane-mcp-server" "stdio"];
        env.PLANE_API_KEY = "\${PLANE_API_KEY}";
        env.PLANE_WORKSPACE_SLUG = "quasara";
        env.PLANE_BASE_URL = "https://plane.quasara.space";
      };
    };

    container.extraVolumes = [
      "/home/xvantz/Documents/Obsidian:/brain:Z"
      ''"/home/xvantz/Documents/Obsidian/3. Resources/Hermes Agent/SOUL.md:/data/.hermes/SOUL.md:Z"''
      ''"/home/xvantz/Documents/Obsidian/3. Resources/Hermes Agent/USER.md:/data/workspace/USER.md:Z"''
      "/home/xvantz/projects/public:/projects:rw"
      "/home/xvantz/.dotfiles:/dotfiles:rw"
      "/run/user/1001/podman/podman.sock:/run/podman/podman.sock"
      "/home/xvantz/.kube:/etc/kube:ro"
    ];

    restart = "always";
    restartSec = 5;
  };

  systemd.services.hermes-agent = {
    after = ["sops-install-secrets.service"];
    wants = ["sops-install-secrets.service"];
    serviceConfig.ExecStartPre = let
      hermesCfg = config.services.hermes-agent;
      destPath = "${hermesCfg.stateDir}/.hermes/.env";
      owner = "${hermesCfg.user}:${hermesCfg.group}";
      base = pkgs.writeText "hermes-env-base" (
        lib.concatStringsSep "\n" (lib.mapAttrsToList (k: v: "${k}=${v}") hermesCfg.environment)
        + lib.optionalString (hermesCfg.environment != {}) "\n"
      );
    in [
      "+${pkgs.writeShellScript "hermes-env-refresh" ''
        set -eu
        INSTALL=${pkgs.coreutils}/bin/install
        CHOWN=${pkgs.coreutils}/bin/chown
        CAT=${pkgs.coreutils}/bin/cat

        $INSTALL -m 0640 ${base} "${destPath}"
        for f in ${lib.escapeShellArgs hermesCfg.environmentFiles}; do
          if [ -r "$f" ]; then
            printf '\n' >> "${destPath}"
            $CAT "$f" >> "${destPath}"
          fi
        done
        $CHOWN ${owner} "${destPath}"
      ''}"
    ];
  };

  # Accepted risk: NOPASSWD podman for xvantz equals root (e.g. -v /:/host).
  # Kept per upstream Hermes agent setup (container socket exec needs
  # passwordless podman); revisit by scoping to exec-only if it starts to bother.
  security.sudo.extraRules = [
    {
      users = ["xvantz"];
      commands = [
        {
          command = "/run/current-system/sw/bin/podman";
          options = ["NOPASSWD"];
        }
      ];
    }
  ];
}
