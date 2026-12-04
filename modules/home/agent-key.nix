{
  config,
  lib,
  pkgs,
  ...
}:

# Lets an agent push while I'm away from 1Password. 1Password can't sign with
# a key while it's locked, and it locks when I leave, so a push sits on its
# prompt until I'm back.
#
# Before leaving I run `agent-key 6h`. It reads the 1Password SSH Key items
# tagged `agent-push` (my unlock is the approval) and loads them into a
# separate ssh-agent that forgets them after the time I gave. Run inside a
# GitHub repo it loads only that repo's key. `agent-key 6h owner/repo` picks
# one by name, and `agent-key 6h --all` loads every tagged key. `agent-push`
# then pushes the current repo through that agent with that repo's key.
#
# Each item is a write deploy key for one GitHub repo, titled `owner/repo`.
# GitHub allows a deploy key on one repo only, and stops at the first key it
# is offered, so a push names its key instead of letting ssh try them in turn.
# The 1Password agent and SSH_AUTH_SOCK are untouched: nothing uses this agent
# unless it asks for it by its socket.

let
  cfg = config.my.home.agentKey;

  state = "${config.home.homeDirectory}/.local/state/agent-key";
  socket = "${state}/agent.sock";

  # owner/repo of the current checkout's origin, empty outside a GitHub repo
  originRepo = ''
    origin_repo() {
      local url
      url=$(git remote get-url origin 2>/dev/null) || return 0

      case "$url" in
        *github.com[:/]*) sed -E 's#^(ssh://)?git@github\.com[:/]##; s#^https://github\.com/##; s#\.git$##' <<<"$url" ;;
      esac
    }
  '';

  agentKey = pkgs.writeShellApplication {
    name = "agent-key";
    # `op` comes from PATH, not from here: on NixOS it has to be the system's
    # setgid wrapper for the desktop app to unlock it
    runtimeInputs = [
      pkgs.openssh
      pkgs.jq
      pkgs.git
    ];
    text = ''
      state="${state}"
      export SSH_AUTH_SOCK="${socket}"

      usage() {
        echo "usage: agent-key <duration, e.g. 6h> [owner/repo | --all] | status | off" >&2
        exit 1
      }

      ${originRepo}

      # ssh-add exits 2 when nothing is listening on the socket
      running() {
        local code=0
        ssh-add -l >/dev/null 2>&1 || code=$?
        [ "$code" -ne 2 ]
      }

      [ $# -ge 1 ] && [ $# -le 2 ] || usage

      case "$1" in
        status)
          if running; then
            ssh-add -l || true
          else
            echo "agent-key: no agent running"
          fi
          exit 0
          ;;

        off)
          if running; then
            ssh-add -D
          fi

          rm -f "$state"/*.pub
          exit 0
          ;;

        -*)
          usage
          ;;
      esac

      duration="$1"

      # Which key: the one named, else the repo I'm standing in, else all of them
      case "''${2:-}" in
        --all) only="" ;;
        "") only=$(origin_repo) ;;
        *) only="$2" ;;
      esac

      mkdir -p "$state"
      chmod 700 "$state"

      if ! running; then
        rm -f "$SSH_AUTH_SOCK"
        ssh-agent -a "$SSH_AUTH_SOCK" >/dev/null
      fi

      items=$(op item list --categories "SSH Key" --tags "${cfg.tag}" --format json)

      # GitHub names are case-insensitive, so the match is too
      if [ -n "$only" ]; then
        items=$(jq --arg only "$only" '[.[] | select((.title | ascii_downcase) == ($only | ascii_downcase))]' <<<"$items")
      fi

      if [ "$(jq length <<<"$items")" -eq 0 ]; then
        echo "agent-key: no SSH Key item tagged ${cfg.tag}''${only:+ titled $only}" >&2
        exit 1
      fi

      # The public key is written out so a push can name the key it wants
      jq -r '.[] | [.id, .vault.id, .title] | @tsv' <<<"$items" | while IFS=$'\t' read -r id vault title; do
        ref="op://$vault/$id"

        op read "$ref/private key?ssh-format=openssh" | ssh-add -q -t "$duration" -
        op read "$ref/public key" >"$state/''${title//\//__}.pub"

        echo "agent-key: $title for $duration"
      done
    '';
  };

  agentPush = pkgs.writeShellApplication {
    name = "agent-push";
    runtimeInputs = [
      pkgs.openssh
      pkgs.git
    ];
    text = ''
      ${originRepo}

      repo=$(origin_repo)

      if [ -z "$repo" ]; then
        echo "agent-push: origin isn't a GitHub repo" >&2
        exit 1
      fi

      key="${state}/''${repo//\//__}.pub"

      if [ ! -f "$key" ] || ! SSH_AUTH_SOCK="${socket}" ssh-add -T "$key" 2>/dev/null; then
        echo "agent-push: no key loaded for $repo, it needs agent-key first" >&2
        exit 1
      fi

      GIT_SSH_COMMAND="ssh -o IdentityAgent=${socket} -o IdentitiesOnly=yes -i $key" exec git push "$@"
    '';
  };
in
{
  options.my.home.agentKey = {
    enable = lib.mkEnableOption "time-boxed deploy keys an agent can push with while I'm away";

    tag = lib.mkOption {
      type = lib.types.str;
      default = "agent-push";
      description = "1Password tag marking the SSH Key items agent-key loads. Each item is titled owner/repo.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      agentKey
      agentPush
    ];
  };
}
