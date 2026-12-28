#!/usr/bin/env bash
# PreToolUse hook: the label nic-approved is Nic's decision, so Claude can't set it.
#
# Everyone here works under the same GitHub account, so the label itself doesn't
# show who set it. Reading, defining and removing it stays allowed.
# This catches the normal commands. It is a guard rail, not a security boundary.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LABEL=nic-approved
INPUT="$(cat)"

for need in jq perl; do
  command -v "$need" >/dev/null 2>&1 && continue
  case "$INPUT" in *"$LABEL"*) echo "approval-guard needs $need to check commands about $LABEL. Install $need first." >&2; exit 2 ;; esac
  exit 0
done

deny() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
}
ONLY_NIC="Only Nic sets $LABEL. Give Nic the link to the issue instead."
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

case "$(printf '%s' "$INPUT" | jq -r '.tool_name // empty')" in
  mcp__*)
    case "$(lower "$(printf '%s' "$INPUT" | jq -c '.tool_input | [.labels?, .label?, .name?]')")" in *"\"$LABEL\""*) deny "$ONLY_NIC" ;; esac
    exit 0 ;;
esac
CMD="$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty')"
case "$CMD" in *gh*) ;; *) exit 0 ;; esac
WORDS="$(printf '%s' "$CMD" | perl "$HERE/shell-commands.pl")" || exit 0 # merge-guard refuses what can't be read

value() { # value <label list given to an option that sets labels>
  case ",$(lower "$1")," in *",$LABEL,"* | *", $LABEL"*) deny "$ONLY_NIC" ;; esac
  case "$1" in *'$'* | *'`'*) deny "Write the label out instead of a variable, so it is clear that it isn't $LABEL." ;; esac
}

while IFS= read -r line; do
  IFS=$'\x1f' read -r -a w <<<"$line"
  [ "${w[0]:-}" = gh ] || continue
  while :; do # gh -R owner/name issue edit ...
    case "${w[1]:-}" in
      -R | --repo) w=(gh "${w[@]:3}") ;;
      -R* | --repo=*) w=(gh "${w[@]:2}") ;;
      *) break ;;
    esac
  done
  all="$(lower "$line")"
  case "${w[1]:-} ${w[2]:-}" in
    "issue edit" | "pr edit" | "issue create" | "pr create" | "issue new" | "pr new")
      for ((i = 3; i < ${#w[@]}; i++)); do
        case "${w[i]}" in
          --add-label | --label | -l) value "${w[i + 1]:-}" ;;
          --add-label=* | --label=*) value "${w[i]#*=}" ;;
          -l?*) value "${w[i]#-l}" ;;
        esac
      done ;;
    "label edit") case "$all" in *"$LABEL"*) deny "$ONLY_NIC" ;; esac ;;
    "api "*)
      case "$all" in *addlabelstolabelable*) deny "Set labels with gh issue edit, so it is clear which ones." ;; esac
      method=""; fields=0; input=0; path=""
      for ((i = 2; i < ${#w[@]}; i++)); do
        case "${w[i]}" in
          -X | --method) method="${w[i + 1]:-}"; i=$((i + 1)) ;;
          --method=*) method="${w[i]#*=}" ;;
          -X?*) method="${w[i]#-X}" ;;
          --input) fields=1; input=1; i=$((i + 1)) ;;
          -f | -F | --field | --raw-field) fields=1; i=$((i + 1)) ;;
          -H | --header | -q | --jq | -t | --template | -p | --preview | --cache | --hostname) i=$((i + 1)) ;;
          -*) ;;
          *) [ -n "$path" ] || path="${w[i]}" ;;
        esac
      done
      [ -n "$method" ] || { [ $fields = 1 ] && method=POST || method=GET; }
      case "$method" in GET | get | HEAD | DELETE | delete) continue ;; esac
      case "$path" in
        */issues/*/labels*) [ $input = 0 ] || deny "Set labels with gh issue edit, so it is clear which ones." ;;
        */issues | */issues/* | */labels*) ;;
        *) continue ;;
      esac
      case "$path" in */comments*) continue ;; esac
      for x in "${w[@]}"; do case "$(lower "$x")" in labels*"=$LABEL" | name="$LABEL" | new_name="$LABEL") deny "$ONLY_NIC" ;; esac; done ;;
  esac
done <<<"$WORDS"
exit 0
