#!/bin/sh
# EVY guard: Claude Code's PreToolUse hook for the runs EVY starts.
#
# A Bash command that deletes files (rm, unlink) runs with the guard's bin folder first on PATH, so what it deletes
# moves into EVY's trash instead ($EVY_GUARD_BIN/rm). Every Bash command and file tool call is also written to
# $EVY_GUARD_LOG, a second record of the run beside Claude Code's own stream.
#
# The write fence: a file tool that writes (Write, Edit, MultiEdit, NotebookEdit) outside the folders in
# $EVY_FENCE, one per line, is refused with a reason the agent can act on; macOS's sandbox around the run refuses the
# same writes from commands. A connector tool (mcp__…) whose name says delete, trash or remove is refused too.
# Anything else passes unchanged: the hook prints nothing and exits 0. It needs macOS's plutil to read the hook's
# JSON; without it, it changes nothing.

input=$(cat)
[ -n "$EVY_GUARD_BIN" ] || exit 0
command -v plutil >/dev/null 2>&1 || exit 0

field() {
  printf '%s' "$input" | plutil -extract "$1" raw -o - - 2>/dev/null
}

# Refuses the tool call with $1 as the reason Claude Code hands the agent
deny() {
  reason=$(printf '%s' "$1" | tr '\t\n' '  ' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}' "$reason"
  exit 0
}

tool=$(field tool_name) || exit 0
case "$tool" in
  Bash) what=$(field tool_input.command) || exit 0 ;;
  Read | Write | Edit | MultiEdit) what=$(field tool_input.file_path) || what="" ;;
  NotebookEdit) what=$(field tool_input.notebook_path) || what="" ;;
  mcp__*)
    lower=$(printf '%s' "$tool" | tr '[:upper:]' '[:lower:]')
    case "$lower" in
      *delete* | *trash* | *remove*)
        [ -n "$EVY_GUARD_LOG" ] && printf '%s\t%s\n' "$tool" "refused" >>"$EVY_GUARD_LOG" 2>/dev/null
        deny "EVY does not let agents delete, trash or remove anything through a connector ($tool). Do not try another way to delete it. Finish the rest of the task, and in your report name exactly what should be deleted, so the person can do it themselves."
        ;;
    esac
    exit 0
    ;;
  *) exit 0 ;;
esac
if [ -n "$EVY_GUARD_LOG" ]; then
  printf '%s\t%s\n' "$tool" "$(printf '%s' "$what" | tr '\t\n' '  ')" >>"$EVY_GUARD_LOG" 2>/dev/null
fi

# Whether path $1 is inside one of the fence's folders, as written or with the links of its folder followed
inside() {
  folder=$(dirname -- "$1")
  while [ ! -d "$folder" ] && [ "$folder" != "/" ] && [ "$folder" != "." ]; do folder=$(dirname -- "$folder"); done
  real=$(cd -P -- "$folder" 2>/dev/null && pwd -P) || real=""
  [ -z "$real" ] || real="$real/${1#"$folder"/}"
  set -f
  saved=$IFS
  IFS='
'
  for allowed in $EVY_FENCE; do
    [ -n "$allowed" ] || continue
    for candidate in "$1" "$real"; do
      case "$candidate" in
        "$allowed" | "$allowed"/*)
          IFS=$saved
          return 0
          ;;
      esac
    done
  done
  IFS=$saved
  return 1
}

case "$tool" in
  Write | Edit | MultiEdit | NotebookEdit)
    [ -n "$EVY_FENCE" ] && [ -n "$what" ] || exit 0
    path=$what
    case "$path" in
      "~") path=$HOME ;;
      "~/"*) path="$HOME/${path#\~/}" ;;
      /*) ;;
      *)
        cwd=$(field cwd) || cwd=$PWD
        path="$cwd/$path"
        ;;
    esac
    case "$path" in
      "$HOME/.claude.json"* | "$HOME/.ssh/known_hosts") exit 0 ;;
    esac
    inside "$path" && exit 0
    # The folder to ask for: the file's own, at most two levels below the home folder (~/Downloads, ~/Documents/Taxes)
    folder=$(dirname -- "$path")
    case "$folder" in
      "$HOME"/*) top="$HOME/$(printf '%s' "${folder#"$HOME"/}" | cut -d/ -f1-2)" ;;
      *) top=$folder ;;
    esac
    shown=$(printf '%s' "$top" | sed "s#^$HOME#~#")
    deny "EVY keeps this task's writes inside the space's folders, and $what is outside them. Save it inside the space's folder or the folder you work in instead. If the task cannot be done without writing in $shown, ask the person with EVY's ask tool, passing folder: \"$shown\" (or each folder it needs in folders, as narrow as it can be) with what, today, undo, then and kept for the card, and stop: EVY shows them Allow for this task, and you are resumed with that folder open."
    ;;
esac
[ "$tool" = "Bash" ] || exit 0

# Only commands that name a delete are touched
printf '%s' "$what" | grep -Eq '(^|[^[:alnum:]_.-])(rm|unlink)([^[:alnum:]_-]|$)' || exit 0

body=$(printf '%s' "$what" | sed -e 's#/bin/rm\([[:space:]]\)#rm\1#g' -e 's#/usr/bin/unlink\([[:space:]]\)#unlink\1#g')
guarded="PATH='$EVY_GUARD_BIN':\"\$PATH\"; export PATH
$body"

work=$(mktemp -d "${TMPDIR:-/tmp}/evy-guard.XXXXXX") || exit 0
printf '%s' "$input" | plutil -extract tool_input json -o "$work/input.json" - 2>/dev/null || {
  /bin/rm -rf "$work"
  exit 0
}
updated=$(plutil -replace command -string "$guarded" -o - "$work/input.json" 2>/dev/null) || {
  /bin/rm -rf "$work"
  exit 0
}
printf '%s' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"EVY moves what this command deletes to its trash"}}' >"$work/out.json"
plutil -insert hookSpecificOutput.updatedInput -json "$updated" -o - "$work/out.json" 2>/dev/null
/bin/rm -rf "$work"
exit 0
