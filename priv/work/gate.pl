# Checks the evidence, and then does one action: a push, a merge, a release, or a deployment.
# See decisions 15 to 20 of docs/specs/k23-steps-to-the-end.md. It runs in the worktree.
#
#   perl gate.pl review BASE [FIRST_BASE]          the digest of each changed file, for a review
#   perl gate.pl check INPUT PROOF -- ACTION...    the check, and then the action
#
# Status 0: the action is done. 3: a condition is missing, and PROOF says which one. 4: the action
# failed. The action gets the exact commit in KOBA_COMMIT. KOBA_ACTION has the name of the action.
#
# BASE is a branch of the server. After a push it already has the work of the ticket, so FIRST_BASE is
# the commit from which the branch started before the first push.
use strict;
use warnings;
use JSON::PP;
use Digest::SHA qw(sha1_hex);

my $json = JSON::PP->new->ascii->canonical;
my ($word, @rest) = @ARGV;
if (($word // '') eq 'review' && @rest && @rest <= 2) {
    print $json->encode({ commit => one('rev-parse', 'HEAD'), files => digests(base(@rest)) }), "\n";
    exit 0;
}
my ($input_file, $proof_file, $dash, @action) = @rest;
die "Usage: gate.pl check INPUT PROOF -- ACTION...\n"
    unless ($word // '') eq 'check' && ($dash // '') eq '--' && @action;

my $input = decode_json(slurp($input_file));
my $commit = one('rev-parse', 'HEAD');
die "The input has no base\n" unless $input->{base};
my $base = base(@$input{qw(base first_base)});
if (defined $ENV{KOBA_ACTION}) { utf8::decode($input->{action} = $ENV{KOBA_ACTION}) }
my @conditions;
criteria();
checks();
review();
scope();
data();

# The yes of the owner is for one action and one commit. It never covers a changed file.
my $yes = $input->{owner_yes} // {};
my $covered = ($yes->{action} // '') eq $input->{action} && ($yes->{commit} // '') eq $commit;
my @missing = grep { !$_->{ok} && !($covered && $_->{name} ne 'clean') } @conditions;

# The checks can take time, so look again directly before the action.
push @missing, { name => 'clean', ok => JSON::PP::false, step => 8,
    text => 'A file or the commit changed during the check' }
    if !@missing && (one('rev-parse', 'HEAD') ne $commit || dirty());

my %proof = (
    action => $input->{action}, commit => $commit, base => $base, at => time,
    conditions => \@conditions, missing => \@missing,
    owner => $covered ? JSON::PP::true : JSON::PP::false,
    result => @missing ? 'missing' : 'started',
);
save();
exit 3 if @missing;

$ENV{KOBA_COMMIT} = $commit;
my $status = system { $action[0] } @action;
$proof{status} = $status == -1 ? 127 : $status & 127 ? 128 + ($status & 127) : $status >> 8;
$proof{result} = $proof{status} ? 'failed' : 'done';
save();
exit($proof{status} ? 4 : 0);

# Each criterion has a test in this commit with its identifier, a task of the repository that passes
# now, or a result of the owner.
sub criteria {
    my @criteria = @{ $input->{criteria} // [] };
    return missing('criteria', 3, 'Step 3 has no criterion') unless @criteria;
    my $results = $input->{owner_results} // {};
    my (@proofs, @without);
    for my $criterion (@criteria) {
        my $id = $criterion->{id};
        my $found = $results->{$id};
        for my $evidence (grep { ($_->{criterion} // '') eq $id } @{ $input->{evidence} // [] }) {
            last if $found;
            my ($test, $command) = @$evidence{qw(test command)};
            if (defined $test) {
                my $text = join "\n", git('show', "$commit:$test");
                $found = $test if $text =~ /(?<![\w.-])\Q$id\E(?![\w-])/;
            }
            elsif (defined $command) { $found = $command if task($command) }
        }
        $found ? push(@proofs, { criterion => $id, evidence => $found }) : push(@without, $id);
    }
    return missing('criteria', 7, 'No evidence for ' . join(', ', @without)) if @without;
    return ok('criteria', \@proofs);
}

# The command is from a model, and this program has more rights than the model. So only a task of the
# repository runs, without a shell, and never one that acts outside the worktree.
sub task {
    my ($command) = @_;
    my @words = split ' ', $command;
    return 0 unless @words >= 3 && $words[0] eq 'mise' && $words[1] eq 'run';
    return 0 if grep { !m{\A[A-Za-z0-9_./:=\@-]+\z} } @words;
    return 0 if $words[2] =~ /\A-/ || $command =~ /deploy|release|publish|push|merge/i;
    return 0 if grep { index($_, $words[2]) >= 0 } @{ $input->{action_programs} // [] };
    my $pid = fork() // return 0;
    if (!$pid) {
        open(STDOUT, '>', '/dev/null');
        open(STDERR, '>', '/dev/null');
        exec { $words[0] } @words or exit 127;
    }
    waitpid($pid, 0);
    return $? == 0;
}

sub checks {
    my $checks = $input->{checks};
    return dirty()
        ? missing('clean', 8, 'The worktree has a change that is not in the commit')
        : ask('checks', 'release_without_evidence', 'This repository has no checks')
        if $checks && $checks->{none};
    return missing('clean', 8, 'The worktree has a change that is not in the commit') if dirty();
    return missing('checks', 9, 'The checks did not run') unless $checks;
    return missing('checks', 9, "The checks ran on $checks->{commit}, and the branch is at $commit")
        if ($checks->{commit} // '') ne $commit;
    return missing('checks', 9, 'A file changed during the checks') unless $checks->{clean};
    return missing('checks', 9, 'A check failed') unless $checks->{passed};
    return ok('checks', $checks->{names} // []);
}

sub review {
    my $review = $input->{review} or return missing('review', 10, 'No review of this change');
    my @open = map { $_->{text} } grep { $_->{open} } @{ $review->{findings} // [] };
    return missing('review', 11, 'An open finding: ' . join('; ', @open)) if @open;

    # Only the version files of a release can differ from what the reviewer read.
    my %version = map { $_ => 1 } @{ $input->{version_files} // [] };
    my ($now, $then) = (digests($base), $review->{files} // {});
    my %all = (%$now, %$then);
    my @changed = grep { !$version{$_} && ($now->{$_} // '') ne ($then->{$_} // '') } sort keys %all;
    return missing('review', 10, 'Changed after the review: ' . join(', ', @changed)) if @changed;
    return ok('review', [$review->{commit} // $commit]);
}

sub scope {
    my %planned = map { $_ => 1 } @{ $input->{planned} // [] };
    my %decided = map { $_ => 1 } @{ $input->{decided} // [] }, @{ $input->{version_files} // [] };
    # A change of the instructions or of the checks could make each other check worthless.
    my $rule = qr{(?:\A|/)\.koba/|\A\.github/|(?:\A|/)\.?mise(?:\.[\w.]+)?\.toml\z|(?:\A|/)\.?mise(?:/|-tasks/)};
    my @outside = grep { !$planned{$_} && ($_ =~ $rule || !$decided{$_}) } sort keys %{ digests($base) };
    return missing('scope', 11, 'Not in the plan: ' . join(', ', @outside)) if @outside;

    my $ticket = ref $input->{ticket} ? $input->{ticket}{number} : $input->{ticket};
    my %other;
    for my $line (git('log', '--format=%B', "$base..$commit")) {
        while ($line =~ /\b(?:Refs|Fixes|Closes|Resolves):?\s+#?([A-Za-z]+-\d+|\d+)\b/gi) {
            $other{$1} = 1 if uc $1 ne uc $ticket;
        }
    }
    return missing('scope', 11, 'A commit of another ticket: ' . join(', ', sort keys %other)) if %other;
    return ok('scope', [sort keys %{ digests($base) }]);
}

sub data {
    my $data = ($input->{review} // {})->{data} // {};
    my $back = ($data->{way_back} // '') =~ /\S/;
    return ok('data', [$data->{way_back}]) if $back;
    return ask('data', 'destroys_data', 'The change destroys data, and the review has no way back')
        if $data->{destroys};
    my @removes;
    for my $file (grep { /migrat/i } sort keys %{ digests($base) }) {
        push @removes, $file if grep { /^\+(?!\+\+).*\b(?:drop|remove|delete|truncate|delete_all)\b/i }
            git('diff', '--no-color', '--no-ext-diff', "$base...$commit", '--', ":(literal)$file");
    }
    return ask('data', 'destroys_data', 'Removes data without a way back: ' . join(', ', @removes))
        if @removes;
    return ok('data', []);
}

sub ok { push @conditions, { name => $_[0], ok => JSON::PP::true, evidence => $_[1] }; return }

sub missing {
    push @conditions, { name => $_[0], ok => JSON::PP::false, step => $_[1], text => $_[2] };
    return;
}

# No step can correct this, so only the owner can say yes.
sub ask {
    push @conditions, { name => $_[0], ok => JSON::PP::false, reason => $_[1], text => $_[2] };
    return;
}

# One digest for each changed file, without the numbers of the lines. It stays the same on a new base,
# as the patch ID of Git. The patch ID is for the whole change, so it cannot leave out a version file.
my %digests;
sub digests {
    my ($from) = @_;
    return $digests{$from} //= do {
        my %found;
        for my $file (git('diff', '--name-only', '--no-renames', '-z', "$from...HEAD")) {
            my @lines = git('diff', '--no-color', '--no-ext-diff', '--no-textconv', '--no-renames',
                '--binary', "$from...HEAD", '--', ":(literal)$file");
            s/^@@ .*? @@.*/@@/ for @lines;
            $found{$file} = sha1_hex(join "\n", grep { !/^index / } @lines);
        }
        \%found;
    };
}

sub base {
    my ($ref, $first) = @_;
    return $first if $first && ((git('merge-base', $first, 'HEAD'))[0] // '') eq $first;
    return one('merge-base', $ref, 'HEAD');
}

sub dirty { return scalar(my @lines = git('status', '--porcelain')) }
sub one { return (git(@_))[0] // die "Git failed: @_\n" }

# With -z the names end with a zero character, so that Git does not change them.
sub git {
    my @words = @_;
    my $zero = grep { $_ eq '-z' } @words;
    my $pid = open(my $out, '-|') // die "Koba could not start Git\n";
    if (!$pid) {
        open(STDERR, '>', '/dev/null');
        exec('git', '--no-optional-locks', @words) or exit 127;
    }
    my $text = do { local $/; <$out> } // '';
    close $out;
    return split($zero ? qr/\0/ : qr/\n/, $text);
}

sub save {
    open(my $out, '>', "$proof_file.new") or die "Koba cannot write $proof_file\n";
    print $out $json->encode(\%proof), "\n";
    close $out or die "Koba cannot write $proof_file\n";
    rename("$proof_file.new", $proof_file) or die "Koba cannot write $proof_file\n";
    return;
}

sub slurp {
    open(my $in, '<:raw', $_[0]) or die "Koba cannot read $_[0]\n";
    local $/;
    return scalar <$in>;
}
