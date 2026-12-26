# Runs the programs of one step in the worktree, and gives Koba the result. It also has the programs
# of Koba for steps 1, 6, 8, 9, 13, 14, and 20. See docs/specs/k23-steps-to-the-end.md.
#
#   perl program.pl run ATTEMPT FOLDER PROGRAM [FOLDER PROGRAM ...]
#   perl program.pl ticket|base|commit|checks|main|tests|report     only `run` starts these
#
# ATTEMPT is the folder of the attempt. It has input.json, and it gets result.json. A program gets
#
#   KOBA_INPUT    the JSON file with the ticket, the commit, and the parts of the earlier steps
#   KOBA_HANDOFF  the file for its own handoff, when it wants to write one
#   KOBA_REPORT   the file for a longer text, only for the owner
#
# Status 0: done. 10: waits for another person or a check. 12: the branch needs the newest base.
# 13: a rule forbids it, and no correction helps, so Koba asks the owner at once. 20: Claude must do this
# step. Each other status is a failure.
#
# Steps 12, 16, and 17 act outside the worktree, so gate.pl first checks the evidence for them.
# result.json then also has its `proof`.
use strict;
use warnings;
use JSON::PP;
use Cwd qw(abs_path getcwd);
use Encode qw(decode encode);
use File::Basename;
use File::Path qw(remove_tree);
use Text::Wrap ();

use constant { WAITS => 10, REFUSED => 13, CLAUDE => 20, OUTPUT => 6000, REPORT => 20_000 };

$| = 1;
my $self = abs_path($0);
our $quiet = 0;
my $json = JSON::PP->new->ascii->canonical;
my %programs = (
    ticket => \&ticket, base  => \&base,  commit => \&commit, checks => \&checks,
    main   => \&main,   tests => \&tests, report => \&report,
);
my %actions = map { $_ => 1 } qw(push-main pull-request release);
my $input;
my ($word, @rest) = @ARGV;
$word //= '';
if ($word eq 'run' && @rest >= 3 && @rest % 2) { exit run(@rest) }
my $program = $programs{$word};
die "Usage: program.pl run ATTEMPT FOLDER PROGRAM...\n" unless $program && $ENV{KOBA_INPUT};
$input = decode_json(slurp($ENV{KOBA_INPUT}));
$program->();
exit 0;

sub run {
    my ($attempt, @words) = @_;
    my $root = getcwd();
    $input = decode_json(slurp("$attempt/input.json"));
    my ($own, $report) = ("$attempt/handoff.json", "$attempt/report.md");
    unlink $own, $report, "$attempt/result.json", "$attempt/proof.json";

    # The configuration of mise in a new worktree is not trusted yet, and nobody can answer here.
    local @ENV{qw(KOBA_ATTEMPT KOBA_INPUT KOBA_HANDOFF KOBA_REPORT)} =
        ($attempt, "$attempt/input.json", $own, $report);
    local @ENV{qw(MISE_TRUSTED_CONFIG_PATHS MISE_YES NO_COLOR GIT_TERMINAL_PROMPT)} = ($root, 1, 1, 0);

    my ($before, $clean) = (head(), !changed());
    my ($status, $output, $proof, $gave, @done) = (0, '');
    while (!$status && (my ($folder, $text) = splice @words, 0, 2)) {
        my $start = time;
        print "Koba runs: $text\n";
        # Koba sees with this line that a program works, also when it looks again for a person.
        tell($ENV{KOBA_AGAIN} ? 'again' : 'note', "Koba runs $text");
        ($status, my $lines) = start($root, $folder, $text);
        $output .= $lines;
        if (-e "$attempt/proof.json") {
            $proof = decode_json(slurp("$attempt/proof.json"));
            $status = $proof->{status} if $proof->{status};
            # An action of Koba says in its last line what it made.
            $gave = eval { decode_json($1) } if !$status && $lines =~ /^(\{.*\})\s*\z/m;
        }
        push @done, { folder => $folder, program => decode('UTF-8', $text), status => $status,
            seconds => time - $start };
    }

    $output = clean($output);
    my $handoff = -e $own ? eval { decode_json(slurp($own)) } // 'not JSON' : undef;
    my $commit = ref $handoff eq 'HASH' ? delete $handoff->{commit} : undef;
    $handoff //= $proof && $proof->{result} eq 'missing'
        ? { summary => line("Koba did not start this: $proof->{missing}[0]{text}", 400) }
        : made($status, $output, @done);
    # The status decides, and not the word of the program.
    if (ref $handoff eq 'HASH') {
        $handoff->{result} = 'failed' if $status;
        $status = 1 if !$status && ($handoff->{result} // '') eq 'failed';
    }

    my $after = head();
    my %result = (
        step => $input->{step}, programs => \@done, status => $status, handoff => $handoff,
        commit => $commit // $gave->{commit} // $after, output => tail($output, OUTPUT),
        clean => $clean && $before eq $after && !changed() ? JSON::PP::true : JSON::PP::false,
        $proof ? (proof => $proof) : (),
        (map { defined $gave->{$_} ? ($_ => $gave->{$_}) : () } qw(version pull_request)),
        -e $report ? (report => substr(decode('UTF-8', slurp($report)), 0, REPORT)) : (),
    );
    save("$attempt/result.json", $json->encode(\%result));

    # Koba already knows that this waits.
    return $status if $status == WAITS && $ENV{KOBA_AGAIN};

    # This program also checks the handoff, and it tells Koba.
    my $told = system $^X, dirname($self) . '/event.pl', 'program', "$attempt/result.json";
    return $status || ($told ? 1 : 0);
}

sub tell { system $^X, dirname($self) . '/event.pl', @_; return }

# Shows the output in the tab, and keeps its end.
sub start {
    my ($root, $folder, $text) = @_;
    my $acts = $input->{step} =~ /\A(?:12|16|17)\z/;
    my @command = ('sh', '-c', $text);
    if ($text =~ /\Akoba:(\S+)(?:\s+(without-approval))?\z/) {
        my ($name, $alone) = ($1, $2);
        # The word is from the default branch, so no change in the worktree corrects it.
        return (REFUSED, "Koba does not know $text\n") if $alone && $name ne 'pull-request';
        return (REFUSED, "Koba starts $text only after the check of the evidence\n")
            unless $programs{$name} || $acts && $actions{$name};
        ($acts, @command) = $actions{$name} ? (1, action($name, $alone)) : (0, $^X, $self, $name);
        # The action is not possible yet, and nothing started.
        return @command if $command[0] =~ /\A\d+\z/;
    }
    elsif ($acts) {
        @command = ('sh', '-c', 'cd "$1" && exec sh -c "$2"', 'koba', $folder, $text);
    }
    local $ENV{KOBA_ACTION} = $folder eq '.' ? $text : "$folder: $text";
    @command = ($^X, dirname($self) . '/gate.pl', 'check', $ENV{KOBA_INPUT},
        "$ENV{KOBA_ATTEMPT}/proof.json", '--', @command) if $acts;
    my $pid = open(my $out, '-|') // return (127, "Koba could not start $text\n");
    if (!$pid) {
        open(STDERR, '>&', \*STDOUT);
        open(STDIN, '<', '/dev/null');
        # gate.pl reads the whole change, so it starts at the root.
        chdir($acts ? $root : "$root/$folder")
            or do { print "The folder $folder does not exist\n"; exit 1 };
        exec { $command[0] } @command or exit 127;
    }
    my $kept = '';
    while (sysread $out, my $part, 8192) {
        print $part;
        $kept = tail($kept . $part, 65_536);
    }
    close $out;
    return ($? & 127 ? 128 + ($? & 127) : $? >> 8, $kept);
}

# The command of action.sh, or a status and its reason.
sub action {
    my ($name, $alone) = @_;
    my ($main, $branch) = @$input{qw(default_branch branch)};
    my @command = ('sh', dirname($self) . '/action.sh', $name, $main);
    return @command if $name eq 'push-main';
    if ($name eq 'pull-request') {
        my ($title, $text) = message();
        save("$ENV{KOBA_ATTEMPT}/body.md", encode('UTF-8', $text));
        return (@command, $branch, encode('UTF-8', $title), "$ENV{KOBA_ATTEMPT}/body.md",
            $alone // ());
    }

    # The version and its notes are the first part of the changelog that has a number.
    my $log = join "\n", git('show', 'HEAD:CHANGELOG.md');
    my ($new, @parts) = ('', split /^## /m, "\n$log");
    shift @parts;
    $new = (shift @parts) =~ s/\A.*//r if @parts && $parts[0] =~ /\A\[?unreleased/i;
    my ($version) = ($parts[0] // '') =~ /\A\[?v?(\d+\.\d+\.\d+[0-9A-Za-z.+-]*)/;
    return (CLAUDE, "CHANGELOG.md has no version.\n") unless $version;
    return (CLAUDE, "CHANGELOG.md has changes that are in no version.\n") if $new =~ /^\s*[-*]\s/m;
    git('fetch', '-q', 'origin', "+refs/heads/$main:refs/remotes/origin/$main");
    my ($status, @tags) = git_status('ls-remote', 'origin', "refs/tags/v$version", "refs/tags/v$version^{}");
    return (1, "Git could not read the tags of the server\n") if $status;
    my ($tree) = git('rev-parse', 'HEAD^{tree}');
    return (CLAUDE, "The server already has version $version, with other content.\n")
        if @tags && !grep { my ($sha) = split /\t/; ((git('rev-parse', "$sha^{tree}"))[0] // '') eq $tree } @tags;
    save("$ENV{KOBA_ATTEMPT}/notes.md", encode('UTF-8', $parts[0] =~ s/\A.*\n\s*//r));
    return (@command, $version, "$ENV{KOBA_ATTEMPT}/notes.md");
}

# The handoff of a program that writes none.
sub made {
    my ($status, $output, @done) = @_;
    my $names = join ', ', map { $_->{program} } @done;
    my ($last) = $output =~ /([^\n]*\S[^\n]*)\s*\z/;
    return {
        result  => $status ? 'failed' : 'done',
        summary => $status == REFUSED && $last ? line($last, 400)
            : $status
            ? line("$done[-1]{program} ended with status $status. " . ($last // ''), 400)
            : line("$names ended with status 0.", 400),
        evidence => $status ? [] : [map { { command => line($_->{program}, 300) } } @done],
    };
}

# Step 1. The comments are only for the steps that need them, so the file names them.
sub ticket {
    my $ticket = $input->{ticket};
    my $text = "# $ticket->{reference}: $ticket->{title}\n\n" . ($ticket->{body} // '') . "\n";
    for my $comment (@{ $ticket->{comments} // [] }) {
        $text .= "\n## Comment of " . ($comment->{author} // 'unknown') . "\n\n$comment->{body}\n";
    }
    save(dirname($ENV{KOBA_ATTEMPT}) . '/ticket.md', encode('UTF-8', $text));

    finish(CLAUDE, "Ticket $ticket->{reference} has no text.") unless ($ticket->{body} // '') =~ /\S/;
    my @same = grep { alike($ticket->{title}, $_->{title}) } @{ $input->{others} // [] };
    finish(CLAUDE, 'Another open ticket has almost the same title: '
        . join(', ', map { "$_->{reference} $_->{title}" } @same)) if @same;
    finish(0, "Ticket $ticket->{reference} has a text, and no other open ticket has almost the same title.");
}

# Two titles are almost the same when they share 4 of 5 words.
sub alike {
    my @words = map { my %seen; [grep { !$seen{$_}++ } lc($_ // '') =~ /\w+/g] } @_;
    my $all = @{ $words[0] } + @{ $words[1] } or return 0;
    my %first = map { $_ => 1 } @{ $words[0] };
    return 2 * grep({ $first{$_} } @{ $words[1] }) / $all >= 0.8;
}

# Step 6. A branch that the server has cannot get a new history without a force push, so it gets a
# merge. The changes of the earlier steps have no commit yet, and Git puts them back at the end.
sub base {
    my ($branch, $main) = @$input{qw(branch default_branch)};
    my ($now) = git('symbolic-ref', '-q', '--short', 'HEAD');
    finish(1, 'The worktree is on ' . ($now // 'no branch') . ", and not on $branch")
        if ($now // '') ne $branch;
    fetch($main);
    my $to = "refs/remotes/origin/$main";
    my $short = (git('rev-parse', '--short', $to))[0];
    my $good = "The branch is on origin/$main at $short.";

    my ($status, @server) = git_status('ls-remote', 'origin', "refs/heads/$branch");
    finish(1, 'Git could not read the branches of the server') if $status;
    @server = grep { /\A[0-9a-f]{40,}\t/ } @server;
    if (@server) {
        git('fetch', '-q', 'origin', "refs/heads/$branch");
        finish(1, "The server has commits on $branch that this worktree does not have")
            if !ancestor((split /\t/, $server[0])[0], 'HEAD');
    }
    finish(0, $good) if ancestor($to, 'HEAD');

    my $how = @server ? 'merge' : 'rebase';
    local $ENV{LC_ALL} = 'C';
    ($status, my @lines) = git_status($how, @server ? '--no-edit' : (), '--autostash', $to);
    print "$_\n" for @lines;
    my @conflicts = git('diff', '--name-only', '--diff-filter=U');
    if ($status) {
        git($how, '--abort');
        finish(1, "Git could not $how the branch on origin/$main. Conflicts: "
            . (join(', ', @conflicts) || 'none'));
    }
    # Git ends with 0 here, and keeps the changes in the stash.
    finish(1, 'The changes without a commit do not fit on the new base. They are in the newest entry '
        . 'of git stash. Conflicts: ' . join(', ', @conflicts))
        if @conflicts || grep { /autostash resulted in conflicts/ } @lines;
    finish(0, $good);
}

# Step 8. One commit for all files that the handoffs name.
sub commit {
    my %named = map { $_ => 1 } map { @{ part($_)->{files} // [] } } 3, 5, 7, 11;
    my @changed = changed();
    my @unknown = grep { !$named{$_} } @changed;
    finish(CLAUDE, 'No step names these changed files: ' . join(', ', @unknown)) if @unknown;
    if (!@changed) {
        my $base = "refs/remotes/origin/$input->{default_branch}";
        finish(0, 'All changes already have a commit.') if git('rev-list', '-1', "$base..HEAD");
        finish(0, 'The branch has no change.', result => 'nothing_to_do');
    }

    my ($subject, $message) = message();
    $message = "$subject\n\n$message";

    my @files = map { encode('UTF-8', $_) } @changed;
    my ($status, @lines) = git_status('--literal-pathspecs', 'add', '-A', '--', @files);
    ($status, @lines) = git_status('commit', '-q', '-m', encode('UTF-8', $message)) unless $status;
    print "$_\n" for @lines;
    finish(1, 'Git made no commit: ' . join(' ', @lines)) if $status;
    finish(0, 'Commit ' . substr(head(), 0, 10) . ' has ' . @changed . ' files.', files => [@changed[0 .. ($#changed > 99 ? 99 : $#changed)]]);
}

# The first line and the text of a commit or of a pull request.
sub message {
    my $text = part(11)->{summary} // part(7)->{summary} // $input->{ticket}{title};
    my ($type) = $input->{branch} =~ m{\A(\w+)/};
    $type = !$type || $type eq 'feature' ? 'feat' : $type;
    (my $subject = $text) =~ s/\.(?:\s.*)?\z//s;
    # A name such as GitHub keeps its first letter.
    $subject =~ s/\A([A-Z])(?=[a-z]*\b)/lc $1/e;
    $subject = line("$type: $subject", 72);
    local $Text::Wrap::columns = 100;
    return ($subject, Text::Wrap::wrap('', '', $text) . "\n\nRefs $input->{ticket}{reference}\n");
}

# Step 9.
sub checks {
    my @checks = @{ $input->{checks} // [] };
    finish(0, 'This repository has no checks.') unless @checks;
    checked('.', @checks);
}

# Runs all checks, so that one correction can have all failures. Nothing works without the setup.
sub checked {
    my ($folder, @checks) = @_;
    my @failed;
    for my $name (@checks) {
        print "mise run $name\n";
        next unless system 'sh', '-c', 'cd "$1" && exec nice -n 10 mise run "$2"', 'koba', $folder, $name;
        push @failed, $name;
        last if $name eq 'checks:setup';
    }
    return @failed if $folder ne '.';
    finish(1, 'These checks failed: ' . join(', ', @failed)) if @failed;
    passed('These checks passed: ', @checks);
}

sub passed {
    my ($text, @checks) = @_;
    finish(0, $text . join(', ', @checks),
        evidence => [map { { command => line("mise run $_", 300) } } @checks[0 .. ($#checks > 39 ? 39 : $#checks)]]);
}

# Step 13.
sub main {
    my $main = $input->{default_branch};
    my $commit = part(12)->{commit} or finish(1, 'Step 12 gave no commit');
    for my $try (1 .. tries(30)) {
        pause() if $try > 1;
        fetch($main);
        finish(0, 'The server has ' . substr($commit, 0, 10) . " on $main.", commit => $commit)
            if ancestor($commit, "refs/remotes/origin/$main");
    }
    finish(WAITS, 'The server does not have ' . substr($commit, 0, 10) . " on $main yet.");
}

# Step 14. Only the tests of exactly this commit count.
sub tests {
    my $commit = part(13)->{commit} or finish(1, 'Step 13 gave no commit');
    my $workflows = git('ls-tree', '-r', '--name-only', $commit, '--', '.github/workflows');
    my ($all, @open) = 0;
    for my $try (1 .. tries(180)) {
        pause() if $try > 1;
        my @tests = server_tests($commit);
        $all = @tests;
        @open = grep { $_->[0] =~ /\A(?:queued|in_progress|waiting|requested|pending)\z/ } @tests;
        my @bad = grep { $_->[0] eq 'completed' ? $_->[1] !~ /\A(?:success|neutral|skipped)\z/
            : $_->[0] =~ /\A(?:failure|error)\z/ } @tests;
        finish(1, 'These tests failed on the server: ' . names(@bad), commit => $commit) if @bad;
        my $text = 'These tests passed on the server: ' . names(@tests);
        finish(0, $text, commit => $commit, evidence => [{ text => line($text, 300) }]) if $all && !@open;
        # The server needs some time before it shows a new test.
        last if !$all && (!$workflows || $try >= 6);
    }
    finish(WAITS, 'These tests still run on the server: ' . names(@open), commit => $commit) if $all;

    my @checks = @{ $input->{checks} // [] };
    finish(0, 'The server and this repository have no tests.', commit => $commit) unless @checks;
    my $copy = "$ENV{KOBA_ATTEMPT}/copy";
    remove_tree($copy);
    my @failed = copy($copy, $commit) ? (packages($copy, @checks), checked($copy, @checks)) : 'copy';
    remove_tree($copy);
    finish(1, 'These checks failed in a clean copy: ' . join(', ', @failed), commit => $commit) if @failed;
    passed('These checks passed in a clean copy of ' . substr($commit, 0, 10) . ': ', @checks);
}

# An error of GitHub is not the same as "no tests".
sub server_tests {
    my ($commit) = @_;
    my @tests;
    for (['check-runs', '.check_runs[] | [.status, (.conclusion // ""), .name] | @tsv'],
        ['status', '.statuses[] | [.state, "", .context] | @tsv'])
    {
        my ($status, @lines) = output('gh', 'api', '--paginate',
            "repos/{owner}/{repo}/commits/$commit/$_->[0]?per_page=100", '--jq', $_->[1]);
        finish(1, 'GitHub did not give the tests: ' . join(' ', @lines)) if $status;
        push @tests, map { [split /\t/, $_, 3] } grep { /\t.*\t/ } @lines;
    }
    return @tests;
}

sub names { return join ', ', map { $_->[2] // '' } @_ }

# A copy with its own files, so that nothing from the worktree can help the checks.
sub copy {
    my ($copy, $commit) = @_;
    my ($source) = git('rev-parse', '--path-format=absolute', '--git-common-dir');
    local $ENV{GIT_LFS_SKIP_SMUDGE} = 1;
    for my $words (['clone', '-q', '--shared', '--no-checkout', $source, $copy],
        ['-C', $copy, 'checkout', '-q', '--detach', $commit])
    {
        my ($status, @lines) = git_status(@$words);
        print "$_\n" for @lines;
        return 0 if $status;
    }
    $ENV{MISE_TRUSTED_CONFIG_PATHS} = $copy;
    return 1;
}

# As `Koba.Tasks.Checks`: a new copy has no packages. An error here is not the result, because the
# check then says what is missing.
sub packages {
    my ($copy, @checks) = @_;
    return if grep { $_ eq 'checks:setup' } @checks;
    for my $file (git('-C', $copy, 'ls-files', '--', 'mix.exs', '*/mix.exs', 'pubspec.yaml', '*/pubspec.yaml')) {
        my @get = $file =~ /mix\.exs\z/ ? qw(mix deps.get)
            : slurp("$copy/$file") =~ /sdk:\s*flutter/ ? qw(flutter pub get) : qw(dart pub get);
        system 'sh', '-c', 'cd "$1" && shift && exec mise exec -- "$@"', 'koba', dirname("$copy/$file"), @get;
    }
    return;
}

# Step 20.
sub report {
    my $ticket = $input->{ticket};
    my (@steps, @open);
    for my $step (1 .. 19) {
        my $part = part($step);
        push @steps, "- Step $step: $part->{summary}" if $part->{summary};
        push @open, map { "- $_->{question}" } @{ $part->{questions} // [] };
    }
    my @proofs;
    for my $step (sort { $a <=> $b } keys %{ $input->{proofs} // {} }) {
        my $proof = $input->{proofs}{$step} or next;
        push @proofs, "- Step $step: `$proof->{action}` at `" . substr($proof->{commit} // '', 0, 10)
            . "`: " . ($proof->{result} // 'unknown') . ($proof->{owner} ? ', with the yes of the owner' : '');
        push @proofs, map { '  - ' . $_->{name} . ': ' . ($_->{ok} ? 'complete' : "missing. $_->{text}") }
            @{ $proof->{conditions} // [] };
    }
    my @evidence = map { '- ' . ($_->{text} // $_->{command} // $_->{test}) } @{ part(19)->{evidence} // [] };
    my $text = "# Report for $ticket->{reference}: $ticket->{title}\n";
    for (['What changed', @steps], ['Proof of each action', @proofs],
        ['Evidence of the real system', @evidence], ['Still open', @open])
    {
        my ($name, @lines) = @$_;
        $text .= "\n## $name\n\n" . join("\n", @lines ? @lines : 'Nothing.') . "\n";
    }
    save($ENV{KOBA_REPORT}, encode('UTF-8', clean_text($text)));
    finish(0, 'The report is ready. Open questions: ' . @open . '.');
}

sub finish {
    my ($status, $summary, %more) = @_;
    print encode('UTF-8', "$summary\n");
    save($ENV{KOBA_HANDOFF}, $json->encode({
        result => $status ? 'failed' : 'done', %more, summary => line($summary, 400) }));
    exit $status;
}

# A missing source is only a text.
sub part {
    my $part = ($input->{parts} // {})->{ $_[0] };
    return ref $part eq 'HASH' ? $part : {};
}

sub tries { return $ENV{KOBA_TRIES} || $_[0] }
sub pause { sleep($ENV{KOBA_WAIT} // 10); return }

sub fetch {
    my ($main) = @_;
    my ($status, @lines) = git_status('fetch', '-q', 'origin', "+refs/heads/$main:refs/remotes/origin/$main");
    finish(1, 'Git could not fetch: ' . join(' ', @lines)) if $status;
    return;
}

sub ancestor { return !(git_status('merge-base', '--is-ancestor', @_))[0] }
sub head { return (git('rev-parse', 'HEAD'))[0] // '' }

# With -z the names end with a zero character, so that Git does not change them.
sub changed {
    local $quiet = 1;
    my (undef, $text) = raw('git', '--no-optional-locks', 'status', '--porcelain', '-z',
        '--no-renames', '--untracked-files=all');
    return map { decode('UTF-8', substr $_, 3) } split /\0/, $text;
}

sub git { local $quiet = 1; my ($status, @lines) = git_status(@_); return $status ? () : @lines }
sub git_status { return output('git', @_) }

sub output {
    my ($status, $text) = raw(@_);
    return ($status, map { decode('UTF-8', $_) } split /\n/, $text);
}

# Both outputs, because an error is the only explanation of Git. A warning is not a file name, so
# `git` and `changed` read only the first one.
sub raw {
    my @command = @_;
    my $pid = open(my $out, '-|') // return (127, "Koba could not start $command[0]");
    if (!$pid) {
        $quiet ? open(STDERR, '>', '/dev/null') : open(STDERR, '>&', \*STDOUT);
        open(STDIN, '<', '/dev/null');
        exec { $command[0] } @command or exit 127;
    }
    my $text = do { local $/; <$out> } // '';
    close $out;
    return ($? & 127 ? 128 + ($? & 127) : $? >> 8, $text);
}

# Removes color codes, and text that looks like a key, as `Koba.Tasks.Checks.clean/1` does.
sub clean { return clean_text(decode('UTF-8', $_[0])) }

sub clean_text {
    my ($text) = @_;
    $text =~ s/\0//g;
    $text =~ s/\e\[[0-9;?]*[A-Za-z]//g;
    $text =~ s/(gh[pousr]_|github_pat_|lin_api_|sk-|xox[abprs]-|AKIA|eyJ)[\w.-]{12,}/[removed]/g;
    $text =~ s/((?:token|secret|password|api_?key|authorization)["']?\s*[:=]\s*)(?:bearer\s+)?\S{8,}/$1\[removed]/gi;
    $text =~ s{(://[^/\s:]+:)[^@\s]+@}{$1\[removed]@}g;
    $text =~ s/\A\s+|\s+\z//g;
    return $text;
}

# One line for a handoff, with a limit in bytes.
sub line {
    my ($text, $max) = @_;
    $text = clean_text($text);
    $text =~ s/[\x00-\x20\x7f]+/ /g;
    return $text if length encode('UTF-8', $text) <= $max;
    chop $text while length encode('UTF-8', $text) > $max - 3;
    $text =~ s/ \S*\z//;
    return "$text...";
}

sub tail { my ($text, $size) = @_; return length $text > $size ? substr($text, -$size) : $text }

sub save {
    my ($path, $text) = @_;
    open(my $out, '>:raw', "$path.new") or die "Koba cannot write $path\n";
    print $out $text;
    close $out or die "Koba cannot write $path\n";
    rename("$path.new", $path) or die "Koba cannot write $path\n";
    return;
}

sub slurp {
    open(my $in, '<:raw', $_[0]) or die "Koba cannot read $_[0]\n";
    local $/;
    return scalar <$in>;
}
