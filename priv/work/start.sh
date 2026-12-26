# Starts an agent for a ticket, on the computer that has the repository. Koba puts the text of
# event.pl into it.
#
#   sh -c "$(cat start.sh)" koba ID CLONE FOLDER BRANCH PLACE START|RESUME MAY_PUSH NAME PROMPT PORT
set -eu
id=$1 clone=$2 folder=$3 branch=$4 place=$5 how=$6 may_push=$7 name=$8 prompt=$9 port=${10}

umask 077
run=$HOME/.koba/runs/$id
mkdir -p "$run"
cat > "$run/event.pl" <<'KOBA_EVENT'
@EVENT@
KOBA_EVENT
printf '#!/bin/sh\nexec perl "%s/event.pl" step "$@"\n' "$run" > "$run/step"
chmod 700 "$run/step"
# Only an agent on the computer of Koba can tell Koba at once.
[ -z "$port" ] || echo "$port $id" > "$run/koba"

fail() { perl "$run/event.pl" failed "$1"; echo "$1" >&2; exit 1; }

case $clone in "~/"*) clone=$HOME/${clone#??} ;; esac
[ -e "$clone/.git" ] || fail "No clone of the repository in $clone"
command -v claude > /dev/null || fail "Claude Code is not installed for this shell"
cd "$clone"

# The worktrees of a clone are not a change of the repository. This file is only on this computer.
case $folder in .worktrees/*)
  if ! git check-ignore -q .worktrees/x; then
    exclude=$(git rev-parse --git-common-dir)/info/exclude
    mkdir -p "$(dirname "$exclude")"
    echo '.worktrees/' >> "$exclude"
  fi ;;
esac

if [ ! -d "$folder" ]; then
  [ "$how" = start ] || fail "The worktree $folder is gone"
  git fetch -q origin 2> "$run/fetch.log" ||
    perl "$run/event.pl" note "Git could not fetch, so the branch starts from the last known state"
  if git show-ref -q --verify "refs/heads/$branch"; then
    git worktree add "$folder" "$branch" > "$run/git.log" 2>&1 || fail "$(tail -n 3 "$run/git.log")"
  elif git show-ref -q --verify "refs/remotes/origin/$branch"; then
    git worktree add --track -b "$branch" "$folder" "origin/$branch" > "$run/git.log" 2>&1 ||
      fail "$(tail -n 3 "$run/git.log")"
  else
    base=$(git symbolic-ref -q --short refs/remotes/origin/HEAD || echo origin/main)
    git worktree add --no-track -b "$branch" "$folder" "$base" > "$run/git.log" 2>&1 ||
      fail "$(tail -n 3 "$run/git.log")"
  fi
fi
cd "$folder"

# Headless nobody can answer, so a rule refuses. In a terminal it asks.
[ "$place" = headless ] && rule=deny || rule=ask
rules='"Bash(gh pr merge:*)","Bash(gh release:*)","Bash(git push --force:*)","Bash(git push -f:*)"'
[ "$may_push" = true ] || rules=$rules',"Bash(git push:*)","Bash(gh pr create:*)"'
hook="[{\"hooks\":[{\"type\":\"command\",\"command\":\"perl '$run/event.pl'\"}]}]"
hooks=
for event in SessionStart UserPromptSubmit PreToolUse PostToolUse PermissionRequest Notification Stop SessionEnd; do
  hooks="$hooks${hooks:+,}\"$event\":$hook"
done
printf '{"permissions":{"allow":["Bash(%s/step:*)"],"%s":[%s]},"hooks":{%s}}\n' \
  "$run" "$rule" "$rules" "$hooks" > "$run/settings.json"

if [ "$how" = start ]; then
  prompt="$prompt

When you start a step, tell Koba its number and what you do, for example:
$run/step 7 \"Write the tests\""
  set -- --session-id "$id"
else
  set -- --resume "$id"
fi
set -- "$@" --settings "$run/settings.json" --name "$name"

if [ "$place" = headless ]; then
  printf '%s\n' "$prompt" > "$run/prompt"
  exec claude --print "$@" --output-format json --permission-mode auto \
    --permission-prompts none < "$run/prompt"
fi
exec claude "$@" -- "$prompt"
