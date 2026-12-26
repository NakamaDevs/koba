# Starts an agent for a ticket, on the computer that has the repository. Koba puts the text of
# event.pl into it.
#
#   sh -c "$(cat start.sh)" koba ID CLONE FOLDER BRANCH PLACE START|RESUME MAY_PUSH NAME PROMPT PORT \
#     DEFAULT_BRANCH [ATTEMPT STEP PROGRAMS]
#
# A run with steps gives the last three. ATTEMPT is also the ID of the conversation. PROGRAMS has one
# line for each program that only Koba starts.
set -eu
id=$1 clone=$2 folder=$3 branch=$4 place=$5 how=$6 may_push=$7 name=$8 prompt=$9 port=${10}
default=${11} attempt=${12:-} step=${13:-} programs=${14:-}

umask 077
all=$HOME/.koba/runs/$id
run=$all${attempt:+/$attempt}
mkdir -p "$run"
cat > "$run/event.pl" <<'KOBA_EVENT'
@EVENT@
KOBA_EVENT
words='step ask'
if [ -n "$attempt" ]; then
  words=handoff
  echo "$step" > "$run/step-number"
  # This file also tells event.pl that only Koba pushes, releases, and deploys.
  printf '%s\n' "$programs" > "$run/refused"
fi
for word in $words; do
  printf '#!/bin/sh\nexec perl "%s/event.pl" %s "$@"\n' "$run" "$word" > "$run/$word"
  chmod 700 "$run/$word"
done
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
/* | ../*) ;;
# The folder above can have files of the repository, so this names only the worktree.
*)
  if [ ! -d "$folder" ] && ! git check-ignore -q "$folder/x"; then
    exclude=$(git rev-parse --git-common-dir)/info/exclude
    mkdir -p "$(dirname "$exclude")"
    echo "/$folder/" >> "$exclude"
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
    [ -z "$default" ] || base=origin/$default
    git worktree add --no-track -b "$branch" "$folder" "$base" > "$run/git.log" 2>&1 ||
      fail "$(tail -n 3 "$run/git.log")"
  fi
fi
cd "$folder"
# `ask` looks here for the files of a question.
pwd > "$run/worktree"

# Headless nobody can answer, so a rule refuses. In a terminal it asks.
[ "$place" = headless ] && rule=deny || rule=ask
rules='"Bash(gh pr merge:*)","Bash(git push --force:*)","Bash(git push -f:*)"'
# `list` and `view` only read. After an option, a rule cannot see the action.
rules=$rules',"Bash(gh release -*)"'
for action in create new edit delete delete-asset upload; do
  rules=$rules',"Bash(gh release '$action':*)"'
done
[ "$may_push" = true ] && [ -z "$attempt" ] || rules=$rules',"Bash(git push:*)","Bash(gh pr create:*)"'
allow='"Bash('$run'/step:*)","Bash('$run'/ask:*)"'
if [ -n "$attempt" ]; then
  rule=deny
  allow='"Bash('$run'/handoff:*)"'
  rules=$rules',"Bash(rex:*)","Bash(gh workflow run:*)","AskUserQuestion"'
  # A strange character can make the settings wrong. event.pl refuses all of these programs.
  rules=$rules$(sed -n 's/^[A-Za-z0-9_.\/: -]\{1,\}$/,"Bash(&:*)"/p' "$run/refused" | tr -d '\n')
fi
hook="[{\"hooks\":[{\"type\":\"command\",\"command\":\"perl '$run/event.pl'\"}]}]"
hooks=
for event in SessionStart UserPromptSubmit PreToolUse PostToolUse PermissionRequest Notification Stop SessionEnd; do
  hooks="$hooks${hooks:+,}\"$event\":$hook"
done
printf '{"permissions":{"allow":[%s],"%s":[%s]},"hooks":{%s}}\n' \
  "$allow" "$rule" "$rules" "$hooks" > "$run/settings.json"

if [ "$how" = start ] && [ -n "$attempt" ]; then
  # Only the steps that read the ticket get its text and its comments.
  case $step in 1 | 2 | 3)
    [ ! -f "$all/ticket.md" ] || prompt="$prompt

The ticket with its comments is in $all/ticket.md" ;;
  esac
  prompt="$prompt

Give the file of the handoff to Koba:
$run/handoff FILE"
  set -- --session-id "$attempt"
elif [ "$how" = start ]; then
  cat > "$run/ask.txt" <<KOBA_ASK
When you need a decision of the owner, write a JSON file in your scratch folder, and give it to Koba:
$run/ask FILE

{"questions": [{
  "question": "Which format does the export use?",
  "why_now": "The tests need one format before the code starts.",
  "facts": [
    {"text": "The import reads CSV.", "file": "lib/import.ex"},
    {"text": "The standard has no types.", "url": "https://www.rfc-editor.org/rfc/rfc4180"}
  ],
  "answers": [
    {"name": "CSV", "result": "Opens in each spreadsheet.", "can_undo": true},
    {"name": "JSON", "result": "Keeps the types.", "can_undo": true}
  ],
  "recommended": {"answer": "CSV", "reason": "The users already import CSV files."},
  "waits": "The code of the export.",
  "continues": "I finish the page before I stop."
}]}

One call has 1 to 4 questions, each with 1 to 5 facts and 2 to 4 answers. A second call replaces
the first one. The program names each wrong part. After a good call, finish what "continues" says,
and then stop. The owner sees the question when you stop, and the answer is your next message.
KOBA_ASK
  prompt="$prompt

When you start a step, tell Koba its number and what you do, for example:
$run/step 7 \"Write the tests\"

$(cat "$run/ask.txt")"
  set -- --session-id "$id"
else
  set -- --resume "${attempt:-$id}"
fi
set -- "$@" --settings "$run/settings.json" --name "$name"

if [ "$place" = headless ]; then
  printf '%s\n' "$prompt" > "$run/prompt"
  exec claude --print "$@" --output-format json --permission-mode auto \
    --permission-prompts none < "$run/prompt"
fi
exec claude "$@" -- "$prompt"
