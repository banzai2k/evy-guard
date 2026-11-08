#!/bin/sh
# EVY guard: a snapshot of a folder before and after an agent run, and one file put back as a snapshot had it.
#
#   snapshot.sh take GIT_DIR FOLDER REF
#     Snapshots FOLDER as a commit named REF and prints the commit, then one line "too-large<TAB>file" for each file
#     left out because it is over 50 MB (undo does not cover those).
#   snapshot.sh put-back GIT_DIR FOLDER COMMIT FILE KEEP
#     Moves FILE (a path inside FOLDER) as it is now to KEEP, then puts it back as COMMIT had it. A file COMMIT did not
#     have stays away, so a file the run added is gone again; nothing is ever deleted.
#
# Each folder has a shadow git repository of its own, GIT_DIR, kept outside it, with the folder as its work tree: the
# folder's own git is never touched, and only what changed since the last snapshot takes room. The person's git
# settings, hooks and filters are left out, so an LFS filter or a signing key can neither slow nor break a snapshot.
# Folders an install or a build makes again by itself (node_modules and the like) stay out of every snapshot.
#
# Exit codes: 2 no such folder or file, 3 the snapshot could not start, 4 the folder could not be read, 5 the folder
# holds too many files, 6 the snapshot or the put-back failed. $EVY_GIT names the git to use.

max_bytes=50000000
max_files=200000
git=${EVY_GIT:-git}
action=${1:-}
gitdir=${2:-}
folder=${3:-}
[ -n "$gitdir" ] && [ -n "$folder" ] || {
  echo "usage: snapshot.sh take GIT_DIR FOLDER REF | put-back GIT_DIR FOLDER COMMIT FILE KEEP" >&2
  exit 64
}

for name in $(env | sed -n 's/^\(GIT_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$name"; done
GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_LITERAL_PATHSPECS=1 GIT_TERMINAL_PROMPT=0 LC_ALL=C
GIT_AUTHOR_NAME=EVY GIT_AUTHOR_EMAIL=snapshots@evy.so GIT_COMMITTER_NAME=EVY GIT_COMMITTER_EMAIL=snapshots@evy.so
export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM GIT_LITERAL_PATHSPECS GIT_TERMINAL_PROMPT LC_ALL
export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL

g() {
  "$git" --git-dir="$gitdir" --work-tree="$folder" -c core.autocrlf=false -c core.safecrlf=false \
    -c core.fsmonitor=false -c core.quotepath=false -c core.hooksPath=/dev/null -c commit.gpgSign=false \
    -c gc.auto=0 -c core.precomposeunicode=true "$@"
}

cd "$folder" 2>/dev/null || exit 2

# put-back
if [ "$action" = put-back ]; then
  commit=${4:-}
  file=${5:-}
  keep=${6:-}
  [ -n "$commit" ] && [ -n "$file" ] && [ -n "$keep" ] || exit 64
  case "/$file/" in */../* | //*) exit 2 ;; esac
  if [ -e "$file" ] || [ -L "$file" ]; then
    mkdir -p -- "$(dirname -- "$keep")" && mv -- "$file" "$keep" || exit 6
  fi
  if g cat-file -e "$commit:$file" 2>/dev/null; then
    mkdir -p -- "$(dirname -- "$file")" && g checkout "$commit" -- "$file" || exit 6
  fi
  exit 0
fi
[ "$action" = take ] || exit 64
ref=${4:-}
[ -n "$ref" ] || exit 64

# The files of a NUL-separated list (on stdin) over the size limit, one per line
too_large() {
  if stat -f %z . >/dev/null 2>&1; then
    xargs -0 stat -f '%z %N' 2>/dev/null
  else
    xargs -0 stat --printf='%s %n\n' 2>/dev/null
  fi | awk -v max="$max_bytes" '{ size = $1; sub(/^[0-9]+ /, ""); if (size + 0 > max) print }'
}

# Left out of every snapshot: the Mac's own clutter, folders that are made again by themselves, and the files listed
# as too large, each matched exactly as it is named
write_excludes() {
  {
    printf '%s\n' .DS_Store "Icon$(printf '\r')" .Trash .Spotlight-V100 .fseventsd
    for rebuilt in node_modules .venv venv __pycache__ .next .turbo .parcel-cache DerivedData .build .pytest_cache \
      .mypy_cache .ruff_cache; do
      printf '%s/\n' "$rebuilt"
    done
    printf '%s\n' "$1" | sed -e '/^$/d' -e 's/[\\*?[]/\\&/g' -e 's#^#/#' -e 's/ $/\\ /'
  } >"$gitdir/info/exclude"
}

mkdir -p -- "$(dirname -- "$gitdir")" || exit 3
if [ ! -f "$gitdir/HEAD" ]; then
  g init --quiet >/dev/null || exit 3
fi
mkdir -p -- "$gitdir/info" || exit 3
big_list="$gitdir/info/evy-too-large"
candidates="$gitdir/info/evy-candidates"

# Files left out as too large last time stay out while they still are; excluded, git lists them no more
big=""
[ -f "$big_list" ] && big=$(tr '\n' '\000' <"$big_list" | too_large)
write_excludes "$big"
g ls-files -z --others --modified --exclude-standard >"$candidates" || exit 4
count=$(tr -cd '\000' <"$candidates" | wc -c | tr -d ' ')
[ "$count" -le "$max_files" ] || exit 5
large=$(too_large <"$candidates")
if [ -n "$large" ]; then
  big=$(printf '%s\n%s\n' "$big" "$large" | sed '/^$/d' | sort -u)
  write_excludes "$big"
  # One that was small enough before leaves the snapshot too
  printf '%s\n' "$large" | while IFS= read -r file; do
    g rm --cached --quiet --ignore-unmatch -- "$file" >/dev/null 2>&1
  done
fi
printf '%s\n' "$big" | sed '/^$/d' >"$big_list"
/bin/rm -f -- "$candidates"

g add --all -- . || exit 6
tree=$(g write-tree) || exit 6
commit=$(g commit-tree "$tree" -m "EVY snapshot $ref") || exit 6
[ -n "$commit" ] && g update-ref "$ref" "$commit" || exit 6
printf '%s\n' "$commit"
printf '%s\n' "$big" | awk 'length($0) { print "too-large\t" $0 }'
