#!/usr/bin/env bash
# On the Mac you sit at: add `strix1-voice`, `strix2-voice` and `aimacmini-voice` to ~/.ssh/config.
# They are the usual hosts plus one reverse forward (127.0.0.1:18762 on the box -> 127.0.0.1:18762
# here, loopback at both ends), so a coding agent on the box can speak through this Mac.
# Each -voice login is its own connection (no ControlMaster), so the forward ends when you log out.
# The plain `strix1` / `strix2` / `aimacmini` aliases are left alone: lab-router tunnels use them
# with ExitOnForwardFailure=yes, and an extra forward there could make them exit.
#
#   scripts/ssh-voice-aliases.sh            add or update the block
#   scripts/ssh-voice-aliases.sh --dry-run  show the block, change nothing
#   scripts/ssh-voice-aliases.sh --remove   take the block out
set -euo pipefail

CFG="$HOME/.ssh/config"
BACKUPS="$HOME/.voice-stack/backups"
START="# >>> voice-stack relay (coding_voiceby_default/scripts/ssh-voice-aliases.sh)"
END="# <<< voice-stack relay"
MODE="add"
for arg in "$@"; do
  case "$arg" in --dry-run) MODE="dry" ;; --remove) MODE="remove" ;; *) echo "unknown option: $arg" >&2; exit 2 ;; esac
done

# HostName comes from the existing -ts alias (Tailscale, works on and off the LAN); re-run to pick up a change.
host_of() { ssh -G "$1" 2>/dev/null | awk '$1=="hostname"{print $2; exit}'; }
block() {
  echo "$START"
  for h in strix1 strix2 aimacmini; do
    hn="$(host_of "$h-ts")"; [[ -n "$hn" && "$hn" != "$h-ts" ]] || continue  # fixed Tailscale address
    printf 'Host %s-voice\n    HostName %s\n    HostKeyAlias %s\n    RemoteForward 127.0.0.1:18762 127.0.0.1:18762\n    ControlMaster no\n    ControlPath none\n' "$h" "$hn" "$h"
  done
  echo "$END"
}
strip() { awk -v s="$START" -v e="$END" '$0==s{skip=1} !skip{print} $0==e{skip=0}' "$CFG"; }

if [[ "$MODE" == "dry" ]]; then block; exit 0; fi
[[ -f "$CFG" ]] || { echo "no $CFG" >&2; exit 1; }
mkdir -p "$BACKUPS"
new="$(mktemp)"; trap 'rm -f "$new"' EXIT
strip | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}' > "$new"
if [[ "$MODE" == "add" ]]; then
  # ssh uses the first value it finds, so the block must come before the fleet-wide
  # `ControlMaster auto` stanza (a shared connection would keep the forward alive
  # for 10 minutes after you log out), but after top-level lines such as Include.
  blk="$(mktemp)"; block > "$blk"; printf '\n' >> "$blk"
  awk -v f="$blk" 'BEGIN{while((getline l < f)>0) b=b l "\n"} !done && /^(Host|Match)[ \t]/{printf "%s", b; done=1} {print} END{if(!done) printf "%s", b}' "$new" > "$new.2"
  mv "$new.2" "$new"; rm -f "$blk"
fi
if cmp -s "$new" "$CFG"; then echo "  $CFG: unchanged"; exit 0; fi
cp -p "$CFG" "$BACKUPS/ssh_config.$(date +%Y%m%d-%H%M%S)"
cat "$new" > "$CFG"   # keeps the file's owner and mode
echo "  $CFG: voice aliases $( [[ $MODE == add ]] && echo added || echo removed)"
printf -- '- %s voice-stack ssh aliases (strix1-voice strix2-voice aimacmini-voice) in ~/.ssh/config (backed up)\n' "$MODE" >> "$HOME/.voice-stack/CHANGELOG.md"
