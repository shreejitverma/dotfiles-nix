{ pkgs, ... }:

{
  # If you use Determinate Nix Installer (recommended), let it manage Nix itself.
  nix.enable = false;

  nixpkgs.config.allowUnfree = true;

  homebrew = {
    enable = true;
    # "none" leaves packages you installed manually with `brew` alone.
    # Use "uninstall" or "zap" only once your Brewfile below is the full
    # source of truth, or it will remove anything not listed here.
    onActivation.cleanup = "none";
    onActivation.autoUpdate = true;
    taps = [
      "openai/tools"
      "randomplum/gtkwave"
      "kshivang/bossterm"
      "kunchenguid/tap"
    ];
    # Installed here but left out on purpose: git, git-lfs, jq, curl, and zsh,
    # which the Nix layer provides, and the libraries and build dependencies
    # nothing calls by name (icu4c@78, libgit2, shared-mime-info,
    # gobject-introspection, desktop-file-utils).
    brews = [
      "autoconf"
      "automake"
      "herdr"
      # C++ toolchain the agent rules assume: CMake presets with Ninja and
      # ccache, and Homebrew LLVM for clang-tidy, clang-format, and the
      # sanitizers Apple clang lacks (MSan, LSan, libFuzzer). llvm stays
      # keg-only; home/darwin.nix links just its lint tools onto PATH.
      "cmake"
      "ninja"
      "ccache"
      "llvm"
      # Dev workflow: per-repo Node (mise, set up in home/darwin.nix),
      # file-watch loops, structural search and rewrite, fixup commits, and
      # the linters the repos' configs already expect.
      # prek is a drop-in runner for the .pre-commit-config.yaml files.
      "mise"
      "watchexec"
      "ast-grep"
      "git-absorb"
      "prek"
      "typos-cli"
      "shfmt"
      "hadolint"
      "markdownlint-cli2"
      "biome"
      "taplo"
      "act"
      # Profiling for the perf-loop toolbox: samply for native code without
      # Instruments, py-spy for Python, cppcheck as a second C++ analyzer.
      "samply"
      "py-spy"
      "cppcheck"
      # Data, containers, network, and API tooling.
      "duckdb"
      "pgcli"
      "csvlens"
      "fx"
      "lazydocker"
      "dive"
      "kubectx"
      "stern"
      "xh"
      "doggo"
      "trippy"
      "gping"
      "oha"
      "grpcurl"
      "buf"
      "websocat"
      "mkcert"
      "trivy"
      "age"
      # Files, documents, and media.
      "yazi"
      "glow"
      "ripgrep-all"
      "sevenzip"
      "pv"
      "yt-dlp"
      "imagemagick"
      "graphviz"
      # macOS: App Store CLI and sudoless Apple Silicon power/GPU monitor.
      "mas"
      "macmon"
      # Runtimes and forge CLIs the forks, agents, and scripts call by name.
      # Node stays Homebrew's: the npm-linked fleet CLIs live in its prefix.
      "node"
      "go"
      "gh"
      "python@3.13"
      "python@3.14"
      # Services behind this machine's own jobs: llama-server for the memory
      # node, rclone for diskguard's archive, tart for runner-up's VMs. softnet
      # is tart's dependency: Homebrew loads a third-party tap's formula only
      # when it is trusted, and only the entries listed here are. apfel serves
      # Apple Intelligence at login; start_service leaves a running one alone.
      "llama.cpp"
      "ollama"
      "rclone"
      "openai/tools/tart"
      "openai/tools/softnet"
      {
        name = "apfel";
        start_service = true;
      }
      "opencode"
      # Git, CI, and supply-chain checks.
      "git-filter-repo"
      "gitleaks"
      "jj"
      "tig"
      "actionlint"
      "bats-core"
      "cosign"
      "syft"
      # C++ and systems work: build tools, then the libraries the quant and
      # HFT repos link against.
      "bazelisk"
      "meson"
      "conan"
      "vcpkg"
      "sccache"
      "mold"
      "lld"
      "lldb"
      "make"
      "distcc"
      "cproto"
      "ceres-solver"
      "double-conversion"
      "fftw"
      "flatbuffers"
      "folly"
      "grpc"
      "hdf5"
      "lapack"
      "nlopt"
      "zeromq"
      "icarus-verilog"
      # gtkwave's tap has no release, only a build of its master branch.
      {
        name = "randomplum/gtkwave/gtkwave";
        args = [ "HEAD" ];
      }
      # Build tools and runtimes for the other languages.
      "gradle"
      "haskell-stack"
      "swi-prolog"
      "rbenv"
      "pipx"
      # Rust. rustup (home/common.nix) owns the toolchains; files/bin/rust-setup
      # adds their components and the few tools Homebrew does not carry.
      # Everyday loop: watch, test, snapshot, expand macros, scaffold.
      "bacon"
      "cargo-nextest"
      "cargo-insta"
      "cargo-expand"
      "cargo-edit"
      "cargo-generate"
      "cargo-binstall"
      # Supply chain and dependencies.
      "cargo-deny"
      "cargo-audit"
      "cargo-auditable"
      "cargo-outdated"
      "cargo-udeps"
      # Proof: coverage, mutation, fuzzing, undefined behavior, features, MSRV.
      "cargo-llvm-cov"
      "cargo-mutants"
      "cargo-fuzz"
      "cargo-careful"
      "cargo-hack"
      "cargo-msrv"
      # Performance and binary inspection.
      "cargo-flamegraph"
      "cargo-show-asm"
      "cargo-bloat"
      # Release, public API, and other targets.
      "cargo-release"
      "cargo-public-api"
      "git-cliff"
      "cbindgen"
      "cargo-zigbuild"
      "wasm-pack"
      # Go test runner, and benchmarks from the shell.
      "gotestsum"
      "hyperfine"
      # Databases, metrics, and Kubernetes clients.
      "postgresql@18"
      "pgstream"
      "mysql"
      "redis"
      "influxdb"
      "grafana"
      "prometheus"
      "kubernetes-cli"
      "k9s"
      "helm"
      "cloudflared"
      # Virtual machines, reverse engineering, and Windows targets.
      "qemu"
      "lima"
      "radare2"
      "winetricks"
      "makensis"
      # Shells to run and test scripts against, and search and terminal tools.
      "bash"
      "dash-shell"
      "fish"
      "oils-for-unix"
      "ack"
      "the_silver_searcher"
      "htop"
      "dtach"
      "rename"
      # Network capture, load, DNS, time, and SSH tools.
      "wireshark"
      "tcpdump"
      "bgpstream"
      "siege"
      "dnsperf"
      "unbound"
      "chrony"
      "openssh"
      "ssh-copy-id"
      # Shell, network, and document tools.
      "coreutils"
      "findutils"
      "gawk"
      "gnu-sed"
      "moreutils"
      "neovim"
      "tree-sitter-cli"
      "tmux"
      "trash"
      "watch"
      "yq"
      "nmap"
      "socat"
      "ffmpeg"
      "pandoc"
      "poppler"
      "epubcheck"
      "xmlstarlet"
      "ical-buddy"
    ];
    casks = [
      "wezterm"
      "amethyst"
      "stats"
      "alt-tab"
      "codex"
      "copilot-cli"
      # Google Cloud login for the google-ultra skill: Colab and Gemini
      # Notebook both read its application-default credential.
      "gcloud-cli"
      "tailscale-app"
      "iterm2"
      "utm"
      "keka"
      "the-unarchiver"
      "pandora"
      "kshivang/bossterm/bossterm"
      "kunchenguid/tap/baby-menu"
      "kunchenguid/tap/pi-launcher"
      "font-jetbrains-mono-nerd-font"
    ];
  };

  environment.systemPackages = with pkgs; [
    starship
  ];

  # Touch ID for sudo, so `rebuild` and other sudo prompts take a fingerprint.
  # reattach makes it work inside tmux and herdr, whose sessions otherwise
  # detach from the GUI login session that Touch ID needs.
  security.pam.services.sudo_local = {
    touchIdAuth = true;
    reattach = true;
  };

  # The application firewall was off. Signed apps are still allowed inbound
  # without a prompt; stealth mode drops unsolicited probes such as ICMP
  # ping. Localhost traffic (dev servers, ollama) is not affected.
  networking.applicationFirewall = {
    enable = true;
    enableStealthMode = true;
    allowSigned = true;
    allowSignedApp = true;
  };

  system.primaryUser = "shreejitverma";
  users.users.shreejitverma = {
    home = "/Users/shreejitverma";
    shell = pkgs.zsh;
  };

  system.defaults = {
    NSGlobalDomain = {
      AppleInterfaceStyle = "Dark";
      KeyRepeat = 2;
      InitialKeyRepeat = 15;
      "com.apple.swipescrolldirection" = false;
      NSAutomaticCapitalizationEnabled = false;
      NSAutomaticPeriodSubstitutionEnabled = false;
      NSAutomaticSpellingCorrectionEnabled = false;
      NSAutomaticQuoteSubstitutionEnabled = false;
      NSNavPanelExpandedStateForSaveMode = true;
      NSNavPanelExpandedStateForSaveMode2 = true;
      AppleShowAllExtensions = true;
      _HIHideMenuBar = true;  # auto-hide the menu bar
    };

    dock.autohide = true;

    finder = {
      AppleShowAllExtensions = true;
      ShowPathbar = true;
      FXPreferredViewStyle = "Nlsv";  # list view by default
      CreateDesktop = false;          # clean desktop
    };

    trackpad = {
      Clicking = true;
    };
  };

  environment.systemPath = [
    "/opt/homebrew/bin"
    "/opt/homebrew/sbin"
    "/run/current-system/sw/bin"
    "/etc/profiles/per-user/shreejitverma/bin"
  ];

  system.stateVersion = 6;
}
