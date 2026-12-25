#!/bin/sh
# EVY guard: the write fence, as the macOS sandbox profile one agent run starts inside.
#
#   fence-profile.sh profile HOME [TEMP] < folders   the profile (EVY starts Claude Code as sandbox-exec -f it)
#   fence-profile.sh list HOME [TEMP] < folders      every folder a write may go to, one per line ($EVY_FENCE)
#   fence-profile.sh places HOME [TEMP]              only the agent's own places (Codex adds them to its roots)
#
# The folders on stdin, one absolute path per line, are the run's: the space's folders, the folders linked to the
# space, the folder the run works in, their git folders, any folder the person allowed for this task, and the run's
# own folder and trash inside EVY's app folder. TEMP is the run's temp folder. Everything else stays as macOS has it:
# reads and the network are open, only writes are fenced.

mode=${1:-}
home=${2:-}
temp=${3:-}
case "$mode" in profile | list | places) ;; *)
  echo "usage: fence-profile.sh profile|list|places HOME [TEMP] < folders" >&2
  exit 64
  ;;
esac
[ -n "$home" ] || exit 64
home=${home%/}

# Where every agent writes as it works: its own config and sessions, the caches of the package managers and build
# tools it runs, and the keychain, where Claude Code keeps its sign-in. Each is inside the home folder.
home_places='.claude
.codex
.hermes
.aside
.agent-browser
.config
.cache
.local
.npm
.pnpm-store
.yarn
.bun
.deno
.node-gyp
.cargo
.rustup
.gradle
.m2
.gem
.bundle
.rye
.swiftpm
.docker
Library/Caches
Library/Logs
Library/pnpm
Library/Developer
Library/Keychains
Library/HTTPStorages'
# The temp folders and the devices every program writes to
system_places='/private/tmp
/private/var/folders
/dev'

# EVY's own app folder: its plugin, the run browser it downloaded, this guard, the runner's settings with every paired
# agent's token, and the trash and snapshots undo reads. No run writes there, whatever folders it brings, except in
# its own two places, which come on stdin: its run folder (Runs/<id>) and its trash (snapshots/trash/<run>).
evy="$home/Library/Application Support/EVY"
# What Claude Code runs in every later session, Talk to EVY's chat among them, which starts outside the fence: its
# settings with their hooks, the hooks' scripts, and the code of its plugins with the lists that say where each is.
# Its sessions, its state file (~/.claude.json) and the rest of ~/.claude stay writable, or Claude Code could not
# keep its sign-in and sessions.
claude_protected='.claude/settings.json
.claude/settings.local.json
.claude/hooks
.claude/plugins/cache
.claude/plugins/marketplaces
.claude/plugins/installed_plugins.json
.claude/plugins/known_marketplaces.json'

# A path with the links of its folders followed, since macOS checks the path a write lands on (/tmp is /private/tmp).
# The part that does not exist yet stays as written.
resolve() {
  dir=$1
  rest=""
  while [ ! -d "$dir" ] && [ "$dir" != "/" ] && [ -n "$dir" ]; do
    rest="/$(basename -- "$dir")$rest"
    dir=$(dirname -- "$dir")
  done
  real=$(cd -P -- "$dir" 2>/dev/null && pwd -P) || real=$dir
  real=${real%/}
  printf '%s\n' "${real:-/}$rest" | sed 's#^//#/#'
}

# Each path as written and as its links lead, each once
both() {
  while IFS= read -r path; do
    path=${path%/}
    [ -n "$path" ] || continue
    printf '%s\n' "$path"
    resolve "$path"
  done | awk '!seen[$0]++'
}

evy_real=$(resolve "$evy")

# Whether a path is EVY's app folder or inside it
in_evy() {
  case "$1" in "$evy" | "$evy"/* | "$evy_real" | "$evy_real"/*) return 0 ;; esac
  return 1
}

# Whether a path is one of a run's own places in EVY's app folder: one folder right inside Runs or snapshots/trash
evy_own() {
  for root in "$evy" "$evy_real"; do
    for kind in Runs snapshots/trash; do
      case "$1" in
        "$root/$kind"/*)
          name=${1#"$root/$kind"/}
          case "$name" in */* | . | .. | "") ;; *) return 0 ;; esac
          ;;
      esac
    done
  done
  return 1
}

places() {
  printf '%s\n' "$home_places" | while IFS= read -r place; do printf '%s/%s\n' "$home" "$place"; done
  printf '%s\n' "$system_places"
  if [ -n "$temp" ]; then
    printf '%s\n' "${temp%/}"
  fi
}

# Each folder as written and as its links lead, in order, each once. A folder inside EVY's app folder that is no
# run's own place is left out.
writable() {
  { [ "$mode" = places ] || cat; places; } | both | while IFS= read -r path; do
    if in_evy "$path" && ! evy_own "$path"; then continue; fi
    printf '%s\n' "$path"
  done
}

if [ "$mode" != profile ]; then
  writable
  [ "$mode" = list ] && printf '%s\n' /tmp /var/folders
  exit 0
fi

# A string in the profile's language, quoted
quoted() {
  printf '"%s"' "$(printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
}

folders=$(writable)

# The profile: everything allowed as before, then every write refused, then writes allowed again only in the run's
# folders and the agent's own places, then refused again in EVY's app folder and Claude Code's own settings, hooks
# and plugins, whatever folder above them the run brought, and last allowed again in the run's own places in EVY's
# app folder. The later rule wins.
echo ";; EVY's write fence for one agent run (evy-guard). Reads and the network stay open."
echo "(version 1)"
echo "(allow default)"
echo "(deny file-write*)"
echo "(allow file-write*"
printf '%s\n' "$folders" | while IFS= read -r path; do
  [ -n "$path" ] && printf '  (subpath %s)\n' "$(quoted "$path")"
done
# Single files: ssh's list of known servers, and Claude Code's state file with its backups beside it
printf '  (literal %s)\n' "$(quoted "$home/.ssh/known_hosts")"
pattern=$(printf '%s' "$home/.claude.json" | sed 's/[][\\^$.|?*+(){}]/\\&/g')
printf '  (regex %s)\n' "$(quoted "^$pattern")"
echo ")"
echo "(deny file-write*"
printf '%s\n' "$evy" | both | while IFS= read -r path; do printf '  (subpath %s)\n' "$(quoted "$path")"; done
printf '%s\n' "$claude_protected" | while IFS= read -r place; do printf '%s/%s\n' "$home" "$place"; done | both |
  while IFS= read -r path; do
    case "$path" in
      *.json) printf '  (literal %s)\n' "$(quoted "$path")" ;;
      *) printf '  (subpath %s)\n' "$(quoted "$path")" ;;
    esac
  done
echo ")"
# Nor is a folder above them moved aside, to come back with other files in it (a move needs both)
echo "(deny file-write-unlink file-write-create"
printf '%s\n' "$home/Library" "$home/Library/Application Support" "$home/.claude" "$home/.claude/plugins" | both |
  while IFS= read -r path; do printf '  (literal %s)\n' "$(quoted "$path")"; done
echo ")"
own=$(printf '%s\n' "$folders" | while IFS= read -r path; do
  [ -n "$path" ] && evy_own "$path" && printf '%s\n' "$path"
done)
if [ -n "$own" ]; then
  echo "(allow file-write*"
  printf '%s\n' "$own" | while IFS= read -r path; do printf '  (subpath %s)\n' "$(quoted "$path")"; done
  echo ")"
fi
