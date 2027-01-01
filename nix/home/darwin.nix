{ config, lib, ... }:

# macOS-only Home Manager layer: the launchd agents (sync-forks and the
# runner-up coordinator), the macOS home directory, and the `rebuild` alias that
# drives nix-darwin.
#
# On macOS this repo owns the whole machine through nix-darwin, so `rebuild`
# activates a system generation. The Linux and WSL profiles have no equivalent
# and activate only the user environment; see linux.nix.

let
  dotfilesDir = config.ic.dotfilesDir;
in
{
  imports = [ ./dotfiles.nix ];

  home.homeDirectory = "/Users/shreejitverma";

  # The flake reference is single-quoted inside the alias body on purpose.
  # files/zsh/ic-workflow.zsh sets EXTENDED_GLOB, which makes `#` a repetition
  # operator, so an unquoted <path>#mac is read as the pattern `ni` + `x#` +
  # `mac`; it matches nothing and the alias dies with "no matches found" before
  # darwin-rebuild is ever reached. Alias expansion is textual, so the quotes
  # have to survive into the expanded command line.
  #
  # sudo because nix-darwin now refuses `switch` from a non-root user ("system
  # activation must now be run as root"); darwin-rebuild still activates Home
  # Manager as this user. setup/mac.sh already runs it the same way.
  programs.zsh.shellAliases.rebuild =
    "sudo /run/current-system/sw/bin/darwin-rebuild switch --flake '${dotfilesDir}#mac'";

  # C++ lint tools on PATH without the compiler. Homebrew's llvm is keg-only
  # (declared in host.nix), so clang-tidy, clang-format, and run-clang-tidy are
  # not on PATH by default, and the Claude C++ rules, subagents, and post-edit
  # hook call them by name. Putting the whole keg's bin on PATH would shadow
  # Apple clang as the default compiler, so only these tools are linked, into a
  # directory of their own. They point at Homebrew's stable opt path, so a brew
  # upgrade needs no rebuild; ic-doctor flags them when llvm is missing.
  # clang-apply-replacements is what `run-clang-tidy -fix` looks up on PATH,
  # and git-clang-format (`git clang-format`) formats only the lines a change
  # touched, which is the right tool when a repo's existing code is not
  # clang-format clean.
  home.file = lib.genAttrs
    (map (t: ".local/share/ic/llvm-tools/${t}") [
      "clang-format"
      "clang-tidy"
      "run-clang-tidy"
      "clang-apply-replacements"
      "git-clang-format"
    ])
    (name: {
      source = config.lib.file.mkOutOfStoreSymlink
        "/opt/homebrew/opt/llvm/bin/${baseNameOf name}";
    });

  # mise (Homebrew, host.nix) switches Node per repo from .nvmrc,
  # .node-version, and .tool-versions; Python stays with uv, so only Node's
  # idiomatic files are honored. Interactive zsh activates mise in
  # ic-workflow.zsh; the shims cover agents and scripts, which never run the
  # prompt hook. With no global version set, a shim outside a pinned repo
  # falls through to Homebrew's node, where the global npm packages live.
  home.sessionVariables.MISE_IDIOMATIC_VERSION_FILE_ENABLE_TOOLS = "node";
  home.sessionPath = [
    "${config.home.homeDirectory}/.local/share/ic/llvm-tools"
    "${config.home.homeDirectory}/.local/share/mise/shims"
  ];

  # Enforce signing only here: the signing key (~/.ssh/id_ed25519_signing,
  # generated manually on this Mac and registered on GitHub) is machine-local,
  # so Linux/WSL activations inherit the format and key from common.nix but
  # never force signing with a key that does not exist there.
  programs.git.signing.signByDefault = true;

  # Daily sync of forked tooling (~/github/*) with their upstream parents,
  # driven by the fleet manifest (~/github/.fleet/manifest.yaml). Runs daily
  # at 10:00; RunAtLoad picks up a run missed while the laptop was asleep or
  # off. The script fast-forwards from upstream (never merges), pushes the
  # fork, re-asserts commit identity, and reinstalls updated tools. Detailed
  # logs land in ~/github/.fleet/logs/sync-YYYYMMDD.log (30-day rotation);
  # the paths below only catch launchd-level stdout/stderr.
  #
  # launchd does not create intermediate directories for StandardOutPath /
  # StandardErrorPath, and RunAtLoad fires at activation - before the external
  # fleet bootstrap has ever run on a fresh machine. The activation step below
  # guarantees the directory exists so the agent can always spawn and reach the
  # script's graceful no-manifest exit.
  home.activation.fleetLogDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run mkdir -p "${config.home.homeDirectory}/github/.fleet/logs"
  '';

  launchd.agents.sync-forks = {
    enable = true;
    config = {
      ProgramArguments = [ "${dotfilesDir}/files/bin/sync-forks" ];
      StartCalendarInterval = [
        { Hour = 10; Minute = 0; }
      ];
      StandardOutPath = "${config.home.homeDirectory}/github/.fleet/logs/launchd.out.log";
      StandardErrorPath = "${config.home.homeDirectory}/github/.fleet/logs/launchd.err.log";
      RunAtLoad = true;
      # Standard, not Background: launchd throttles Background jobs' CPU and
      # I/O so hard that the first scheduled daily run took 3.5 hours (a make
      # install crawled for 75 minutes, a pnpm build for 87) and two fetches
      # hung ~17 minutes before failing. The sync does real builds; it needs
      # normal QoS.
      ProcessType = "Standard";
    };
  };

  # runner-up coordinator: self-hosted GitHub Actions runners for the
  # repositories its setup file serves, one fresh tart clone per job on this
  # Mac (see the runner-up entry in ~/github/.fleet/manifest.yaml and the
  # runner-up skill). The setup file is the switch: launchd starts and keeps
  # the coordinator alive only while it exists, so a Mac without a setup runs
  # nothing and does not respawn a coordinator that exits for want of one.
  # It runs the fleet build in ~/go/bin; the setup names no `release`, so the
  # coordinator never replaces that build with a downloaded one, and the
  # fleet's install script restarts this agent after each rebuild.
  # AbandonProcessGroup keeps running jobs' place runners alive through a
  # coordinator stop or restart, as upstream's README requires.
  # Standard, not Background, for the same throttling reason as sync-forks.
  launchd.agents.runner-up = {
    enable = true;
    config = {
      ProgramArguments = [ "${config.home.homeDirectory}/go/bin/runner-up" "serve" ];
      EnvironmentVariables.PATH =
        "${config.home.homeDirectory}/go/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin";
      KeepAlive.PathState = {
        "${config.home.homeDirectory}/Library/Application Support/runner-up/config.json" = true;
      };
      AbandonProcessGroup = true;
      ProcessType = "Standard";
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/runner-up.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/runner-up.log";
    };
  };
}
