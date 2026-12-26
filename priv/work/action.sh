# The actions of Koba for steps 12 and 16. Only gate.pl starts them, with the commit that it checked.
# Each one first looks if it is already done, so a second start is safe. None uses a force push or
# the right of an administrator.
#
#   sh action.sh push-main DEFAULT_BRANCH
#   sh action.sh pull-request DEFAULT_BRANCH BRANCH TITLE BODY_FILE [without-approval]
#   sh action.sh release DEFAULT_BRANCH VERSION NOTES_FILE
#
# Status 0: done. 10: waits for another person or a check. 11: a person asks for changes.
# 12: the branch needs the newest base. 13: a rule forbids it, so no correction helps. The last line of
# the output is JSON for the handoff, or the reason.
set -eu
commit=${KOBA_COMMIT:?Only gate.pl starts this}
action=$1 main=$2
shift 2

say() { echo "$1" >&2; }
fetch() { git fetch -q origin "+refs/heads/$main:refs/remotes/origin/$main"; }
on_main() { git merge-base --is-ancestor "$commit" "refs/remotes/origin/$main"; }

# A `pre-push` hook can work longer than a silent SSH connection lives. Without a command of the owner,
# Git uses `ssh`, and only then this adds a sign of life each 30 seconds.
if [ -z "${GIT_SSH_COMMAND:-}${GIT_SSH:-}" ] && ! git config --get core.sshCommand > /dev/null; then
  export GIT_SSH_COMMAND='ssh -o ServerAliveInterval=30'
fi
log=$(mktemp -d)
trap 'rm -rf "$log"' EXIT

# Pushes the commit to this name on the server. The connection can end with an error after the server
# took the commit, so the server decides. Status 13: a rule of the server forbids the push.
push() {
  { git push -q origin "$commit:$1" 2>&1 || : > "$log/failed"; } | tee "$log/push" >&2
  [ -e "$log/failed" ] || return 0
  rm -f "$log/failed"
  if git ls-remote origin "$1" | grep -qxF "$commit	$1"; then
    say "The push ended with an error, but the server has the commit"
    return 0
  fi
  # The words in the brackets are from the server, so Git does not translate them.
  if grep -qE '^ ! \[.*\((.*hook declined|push declined due to repository rule violations)\)' "$log/push"; then
    say "A rule of the server does not permit this push to ${1#refs/*/}"
    return 13
  fi
  return 1
}

# The route of the repository, from the server: "alone" for `solo` and `agent`, "none" without the
# file, and "approval" for each other value and for a broken file.
route() {
  file=.nakama/delivery.json
  found=$(git ls-tree --name-only "refs/remotes/origin/$main" -- "$file")
  [ -n "$found" ] || { echo none; return; }
  git show "refs/remotes/origin/$main:$file" | perl -MJSON::PP -e '
    my $data = eval { local $/; decode_json(<STDIN>) };
    my $mode = ref $data eq "HASH" ? $data->{mode} // "" : "";
    print $mode =~ /\A(?:solo|agent)\z/ ? "alone" : "approval"'
}

# GitHub gives no decision when its own rules ask for no approval, so the reviews count too: the last
# word of each person who can write, and an approval of exactly this commit.
approved() {
  gh pr view "$number" --json reviewDecision,reviews | perl -MJSON::PP -e '
    my $data = decode_json(do { local $/; <STDIN> });
    my %last;
    for my $review (sort { $a->{submittedAt} cmp $b->{submittedAt} } @{ $data->{reviews} }) {
      next unless $review->{authorAssociation} =~ /\A(?:OWNER|MEMBER|COLLABORATOR)\z/;
      next unless $review->{state} =~ /\A(?:APPROVED|CHANGES_REQUESTED|DISMISSED)\z/;
      $last{ $review->{author}{login} } = $review;
    }
    my @last = values %last;
    exit 1 if ($data->{reviewDecision} || "APPROVED") ne "APPROVED";
    exit 1 if grep { $_->{state} eq "CHANGES_REQUESTED" } @last;
    exit !grep { $_->{state} eq "APPROVED" && $_->{commit}{oid} eq $ARGV[0] } @last' "$commit"
}

push_main() {
  fetch
  if on_main; then say "The server already has this commit"; return 0; fi
  # A repository that names this program permits the push, but its route is stronger.
  [ "$(route)" != approval ] || {
    say "Koba does not push to $main: .nakama/delivery.json asks for a pull request with an approval"
    exit 13; }
  git merge-base --is-ancestor "refs/remotes/origin/$main" "$commit" || {
    say "The server has newer commits on $main"; exit 12; }
  push "refs/heads/$main" || {
    status=$?
    # Another push can be first, and then the branch needs a new base. It can also have this commit.
    fetch
    on_main || {
      git merge-base --is-ancestor "refs/remotes/origin/$main" "$commit" || exit 12
      exit "$status"; }
  }
  fetch
  on_main || { say "The server does not show the commit on $main"; exit 1; }
}

field() { gh pr view "$number" --json "$1" --jq ".$1 // \"\""; }

case $action in
push-main)
  push_main
  printf '{"commit":"%s"}\n' "$commit"
  ;;

pull-request)
  branch=$1 title=$2 body=$3 alone=${4:-}
  number=$(gh pr list --head "$branch" --base "$main" --state all --json number,state,headRefOid \
    --jq "map(select(.state == \"OPEN\" or (.state == \"MERGED\" and .headRefOid == \"$commit\"))) | .[0].number // \"\"")
  if [ -z "$number" ] || [ "$(field state)" != MERGED ]; then
    push "refs/heads/$branch"
    if [ -z "$number" ]; then
      gh pr create --head "$branch" --base "$main" --title "$title" --body-file "$body" >&2
      number=$(gh pr list --head "$branch" --base "$main" --state open --json number --jq '.[0].number // ""')
      [ -n "$number" ] || { say "GitHub shows no pull request for $branch"; exit 1; }
    fi
    [ "$(field reviewDecision)" != CHANGES_REQUESTED ] || {
      say "A person asks for changes in pull request $number"; exit 11; }
    case $(field mergeStateStatus) in
    # UNSTABLE is not here: a check that is not required still runs, or it failed.
    CLEAN | HAS_HOOKS) ;;
    BEHIND | DIRTY) say "Pull request $number needs the newest $main"; exit 12 ;;
    *) say "Pull request $number waits for another person or for a check"; exit 10 ;;
    esac
    fetch
    case $(route) in alone) ;; none) [ "$alone" = without-approval ] || approved ;; *) approved ;; esac || {
      say "Pull request $number waits for the approval of a person"; exit 10; }
    # The repository says which kinds of a merge it permits.
    how=$(gh repo view --json mergeCommitAllowed,squashMergeAllowed --jq \
      'if .mergeCommitAllowed then "--merge" elif .squashMergeAllowed then "--squash" else "--rebase" end')
    gh pr merge "$number" "$how" --match-head-commit "$commit" >&2
    [ "$(field state)" = MERGED ] || { say "Pull request $number waits in the queue"; exit 10; }
  fi
  merged=$(gh pr view "$number" --json mergeCommit --jq '.mergeCommit.oid // ""')
  printf '{"commit":"%s","pull_request":"%s"}\n' "${merged:-$commit}" "$number"
  ;;

release)
  version=$1 notes=$2
  case $version in '' | *[!0-9A-Za-z.+-]*) say "The version is not valid"; exit 1 ;; esac
  tag=v$version
  # A merge on the server can give the same content another commit. The checks were for the content.
  fetch
  if ! on_main && [ "$(git rev-parse "refs/remotes/origin/$main^{tree}")" = "$(git rev-parse "$commit^{tree}")" ]; then
    commit=$(git rev-parse "refs/remotes/origin/$main")
  fi
  # An answer with an error is not the same as "no tag".
  known=$(git ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}")
  if [ -n "$known" ]; then
    case $known in
    *"$commit"*) say "The server already has the tag $tag" ;;
    *) say "The tag $tag is on another commit"; exit 1 ;;
    esac
  fi
  push_main
  [ -n "$known" ] || push "refs/tags/$tag"
  if gh release view "$tag" > /dev/null 2>&1; then
    say "The release $tag already exists"
  else
    gh release create "$tag" --verify-tag --title "$tag" --notes-file "$notes" >&2
  fi
  printf '{"commit":"%s","version":"%s"}\n' "$commit" "$version"
  ;;

*) say "Koba does not know the action $action"; exit 1 ;;
esac
