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
    taps = [ ];
    brews = [
      "autoconf"
      "herdr"
      # C++ toolchain the agent rules assume: CMake presets with Ninja and
      # ccache, and Homebrew LLVM for clang-tidy, clang-format, and the
      # sanitizers Apple clang lacks (MSan, LSan, libFuzzer). llvm stays
      # keg-only; home/darwin.nix links just its lint tools onto PATH.
      "cmake"
      "ninja"
      "ccache"
      "llvm"
      # Dev workflow: per-repo runtimes (.nvmrc, .tool-versions,
      # .python-version), file-watch loops, structural search and rewrite,
      # fixup commits, and the linters the repos' configs already expect.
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
    ];
    casks = [
      "wezterm"
      "amethyst"
      "stats"
      "alt-tab"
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
