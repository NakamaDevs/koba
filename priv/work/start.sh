# Starts an agent for a ticket, on the computer that has the repository. Koba puts the text of
# event.pl, claude.pl, and worktree.sh into it, and for step 10 also gate.pl.
#
#   sh -c "$(cat start.sh)" koba ID CLONE FOLDER BRANCH PLACE START|RESUME MAY_PUSH NAME PROMPT PORT \
#     DEFAULT_BRANCH [ATTEMPT STEP PROGRAMS FIRST_BASE SCHEMA]
#
# A run with steps gives the last five. ATTEMPT is also the ID of the conversation. PROGRAMS has one
# line for each program that only Koba starts. FIRST_BASE is where the branch started before a push.
# SCHEMA is the form of the result.
set -eu
id=$1 clone=$2 folder=$3 branch=$4 place=$5 how=$6 may_push=$7 name=$8 prompt=$9 port=${10}
default=${11} attempt=${12:-} step=${13:-} programs=${14:-} first=${15:-}

umask 077
all=$HOME/.koba/runs/$id
run=$all${attempt:+/$attempt}
mkdir -p "$run"
cat > "$run/event.pl" <<'KOBA_EVENT'
@EVENT@
KOBA_EVENT
words='step ask'
if [ -n "$attempt" ]; then
  words=
  echo "$step" > "$run/step-number"
  # This file also tells event.pl that only Koba pushes, releases, and deploys.
  printf '%s\n' "$programs" > "$run/refused"
  printf '%s\n' "${16}" > "$run/schema.json"
  cat > "$run/claude.pl" <<'KOBA_CLAUDE'
@CLAUDE@
KOBA_CLAUDE
  # With --print, a command in the background has the same time as another command.
  export CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=3600000
fi
for word in $words; do
  printf '#!/bin/sh\nexec perl "%s/event.pl" %s "$@"\n' "$run" "$word" > "$run/$word"
  chmod 700 "$run/$word"
done
# Only an agent on the computer of Koba can tell Koba at once.
[ -z "$port" ] || echo "$port $id" > "$run/koba"

fail() { perl "$run/event.pl" failed "$1"; echo "$1" >&2; exit 1; }
command -v claude > /dev/null || fail "Claude Code is not installed for this shell"

@WORKTREE@

if [ "$step" = 10 ] && [ "$how" = start ]; then
  cat > "$run/gate.pl" <<'KOBA_GATE'
@GATE@
KOBA_GATE
  # What the reviewer reads. The check before an action compares it with what is there then.
  if perl "$run/gate.pl" review "refs/remotes/origin/${default:-HEAD}" "$first" > "$run/review.json"; then
    perl "$run/event.pl" review "$run/review.json"
  fi
fi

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
  allow=
  rules=$rules',"Bash(rex:*)","Bash(gh workflow run:*)","AskUserQuestion"'
  # A strange character can make the settings wrong. event.pl refuses all of these programs.
  rules=$rules$(sed -n 's/^[A-Za-z0-9_.\/: -]\{1,\}$/,"Bash(&:*)"/p' "$run/refused" | tr -d '\n')
fi
hook="[{\"hooks\":[{\"type\":\"command\",\"command\":\"perl '$run/event.pl'\"}]}]"
hooks=
for event in SessionStart UserPromptSubmit PreToolUse PostToolUse PostToolUseFailure \
  PermissionDenied PermissionRequest Notification Stop StopFailure SessionEnd; do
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
  set -- --resume "$id"
fi

if [ -n "$attempt" ]; then
  printf '%s\n' "$prompt" > "$run/prompt"
  exec perl "$run/claude.pl" "$place" "$attempt" "$how" "$name" "$clone"
fi
set -- "$@" --settings "$run/settings.json" --name "$name"

if [ "$place" = headless ]; then
  printf '%s\n' "$prompt" > "$run/prompt"
  exec claude --print "$@" --output-format json --permission-mode auto \
    --permission-prompts none < "$run/prompt"
fi
exec claude "$@" -- "$prompt"
