#!/bin/sh
# EVY guard: the write fence, as the macOS sandbox profile one agent run starts inside.
#
#   fence-profile.sh profile HOME [TEMP] < folders   the profile (EVY starts Claude Code as sandbox-exec -f it)
#   fence-profile.sh list HOME [TEMP] < folders      every folder a write may go to, one per line ($EVY_FENCE)
#   fence-profile.sh places HOME [TEMP]              only the agent's own places (Codex adds them to its roots)
#
# The folders on stdin, one absolute path per line, are the run's: the space's folders, the folders linked to the
# space, the folder the run works in, their git folders and any folder the person allowed for this task. TEMP is the
# run's temp folder. Everything else stays as macOS has it: reads and the network are open, only writes are fenced.

mode=${1:-}
home=${2:-}
temp=${3:-}
case "$mode" in profile | list | places) ;; *)
  echo "usage: fence-profile.sh profile|list|places HOME [TEMP] < folders" >&2
  exit 64
  ;;
esac
[ -n "$home" ] || exit 64

# Where every agent writes as it works: its own config and sessions, the caches of the package managers and build
# tools it runs, EVY's own app folder (the trash its deletes go to) and the keychain, where Claude Code keeps its
# sign-in. Each is inside the home folder.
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
Library/HTTPStorages
Library/Application Support/EVY'
# The temp folders and the devices every program writes to
system_places='/private/tmp
/private/var/folders
/dev'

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

places() {
  printf '%s\n' "$home_places" | while IFS= read -r place; do printf '%s/%s\n' "${home%/}" "$place"; done
  printf '%s\n' "$system_places"
  if [ -n "$temp" ]; then
    printf '%s\n' "${temp%/}"
  fi
}

# Each folder as written and as its links lead, in order, each once
writable() {
  { [ "$mode" = places ] || cat; places; } | while IFS= read -r path; do
    path=${path%/}
    [ -n "$path" ] || continue
    printf '%s\n' "$path"
    resolve "$path"
  done | awk '!seen[$0]++'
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

# The profile: everything allowed as before, then every write refused, then writes allowed again only in the run's
# folders and the agent's own places. The later rule wins.
echo ";; EVY's write fence for one agent run (evy-guard). Reads and the network stay open."
echo "(version 1)"
echo "(allow default)"
echo "(deny file-write*)"
echo "(allow file-write*"
writable | while IFS= read -r path; do printf '  (subpath %s)\n' "$(quoted "$path")"; done
# Single files: ssh's list of known servers, and Claude Code's state file with its backups beside it
printf '  (literal %s)\n' "$(quoted "${home%/}/.ssh/known_hosts")"
pattern=$(printf '%s' "${home%/}/.claude.json" | sed 's/[][\\^$.|?*+(){}]/\\&/g')
printf '  (regex %s)\n' "$(quoted "^$pattern")"
echo ")"
