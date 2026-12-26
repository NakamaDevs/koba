# Writes one line for Koba. A hook of Claude Code gives its data on the input.
#
#   perl event.pl            a hook
#   perl event.pl step 7 …   the step that the agent works on
#   perl event.pl ask FILE   questions for the owner, as docs/specs/k21-questions.md says
#   perl event.pl handoff FILE  the result of a step, as docs/specs/k23-steps-to-the-end.md says
#   perl event.pl program FILE  the result of program.pl
#   perl event.pl review FILE   the digests of the changed files, from gate.pl
#   perl event.pl note|failed TEXT
use strict;
use warnings;
use JSON::PP;
use File::Basename;
use IO::Socket::INET;
use POSIX ();
use B ();

my ($kind, @words) = @ARGV;
my %line = (at => time);
my $answer;
my $wrong = 0;

if ($kind) {
    %line = (%line, event => $kind);
    if ($kind eq 'step') {
        my $number = shift(@words) // '';
        die "Usage: step NUMBER TEXT, with a number from 1 to 20\n"
            unless $number =~ /^\d+$/ && $number >= 1 && $number <= 20;
        $line{step} = $number + 0;
    }
    $line{text} = utf8(join(' ', @words));
    if ($kind eq 'ask') {
        $line{questions} = questions(@words);
        $line{text} = join(' ', map { $_->{question} } @{ $line{questions} });
    }
    if ($kind eq 'handoff') {
        $line{handoff} = handoff(@words);
        $line{text} = $line{handoff}{summary};
    }
    if ($kind eq 'program') {
        $line{result} = program(@words);
        $line{text} = $line{result}{handoff}{summary};
    }
    if ($kind eq 'review') {
        open(my $in, '<:raw', $words[0] // '') or die "Koba cannot read the digests\n";
        $line{review} = JSON::PP->new->utf8->decode(do { local $/; <$in> });
        $line{text} = '';
    }
}
else {
    local $/;
    my $data = eval { JSON::PP->new->utf8->decode(<STDIN>) } or exit 0;
    my $input = ref $data->{tool_input} eq 'HASH' ? $data->{tool_input} : {};
    my ($question) = ref $input->{questions} eq 'ARRAY' ? @{ $input->{questions} } : ();

    # The command and the content of a file can have a secret, so they do not go to Koba.
    my $text = $data->{last_assistant_message} // $data->{message} // $data->{prompt}
        // ($question && $question->{question}) // $input->{description}
        // $input->{file_path} // $input->{pattern} // $input->{url} // '';
    %line = (
        %line,
        event => $data->{hook_event_name},
        text  => "$text",
        $data->{tool_name}         ? (tool => $data->{tool_name})         : (),
        $data->{notification_type} ? (kind => $data->{notification_type}) : (),
        $data->{tool_use_id}       ? (id => $data->{tool_use_id})         : (),
        $data->{agent_id}          ? (agent => $data->{agent_id})         : (),
    );
    # A command in the background, or a timer, starts the next turn by itself.
    my $works = grep { ref $_ eq 'ARRAY' && @$_ } @$data{qw(background_tasks session_crons)};
    $line{background} = JSON::PP::true if $works;
    if (($data->{hook_event_name} // '') eq 'StopFailure') {
        $line{error} = $data->{error} // 'unknown';
        my $resets = resets($text);
        $line{resets} = $resets if $resets;
    }

    # Only a decision of the owner may stop the work. Each other question gets a no, and the agent
    # finds another way. Without this, the terminal waits for an answer to a strange command.
    my $tool = $data->{tool_name} // '';
    my $steps = -e dirname($0) . '/refused';
    my $reason = $steps && ($data->{hook_event_name} // '') eq 'PreToolUse'
        && refused($tool, $input->{command});
    if ($reason) {
        $line{event} = 'refused';
        $answer = {
            hookSpecificOutput => {
                hookEventName            => 'PreToolUse',
                permissionDecision       => 'deny',
                permissionDecisionReason => $reason,
            },
        };
    }
    elsif (($data->{hook_event_name} // '') eq 'PermissionRequest'
        && ($steps || $tool !~ /^(?:AskUserQuestion|ExitPlanMode)$/
        && ($input->{command} // '') !~ /\bgit\b[^\n;|&]*\bpush\b|\bgh\s+(?:pr\s+(?:merge|create)|release)\b/))
    {
        $line{event} = 'refused';
        $answer = {
            hookSpecificOutput => {
                hookEventName => 'PermissionRequest',
                decision      => {
                    behavior => 'deny',
                    message  => 'Koba refused this without a question to the owner. Use a simpler '
                        . 'command: one action in each call, and a longer script in a file of your '
                        . 'scratch folder. Do not reach a refused action in another way. When you '
                        . 'cannot work without it, '
                        . ($steps ? 'say it in the handoff.' : 'stop and ask the owner.'),
                },
            },
        };
    }
}

$line{text} = substr($line{text}, 0, 4000);
print JSON::PP->new->ascii->canonical->encode($answer) if $answer;
open(my $file, '>>', dirname($0) . '/events.jsonl') or exit 0;
syswrite($file, JSON::PP->new->ascii->canonical->encode(\%line) . "\n");
print "Koba has the question. Now stop, so that the owner can answer.\n" if ($kind // '') eq 'ask';
print "Koba has the handoff. Now stop, because this step is done.\n" if ($kind // '') eq 'handoff';

close $file;

# Koba reads the line at once. When Koba is off or busy, it finds the line at its next look.
# Without this, a write to a Koba that is off stops this program, and then also the step.
$SIG{PIPE} = 'IGNORE';
if (open(my $koba, '<', dirname($0) . '/koba')) {
    my ($port, $id) = split ' ', <$koba> // '';
    my $socket = $port && IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 1);
    print $socket "POST /hooks/agents/$id HTTP/1.1\r\nHost: 127.0.0.1\r\n"
        . "Content-Length: 0\r\nConnection: close\r\n\r\n" if $socket;
}
exit $wrong;

# Why a step may not do this, or nothing. Only a program of Koba acts, after it checked the evidence.
# This stops a mistake and not an attack: a script in a file can still do each action.
sub refused {
    my ($tool, $command) = @_;
    return 'Nobody can answer in this step. Decide by yourself, and write the decision in the handoff. '
        . 'The handoff can also have a question for the owner.' if $tool eq 'AskUserQuestion';
    my $action = 'Only Koba pushes, merges, releases, and deploys, after it checked the evidence. '
        . 'Do not do this in another way. Finish your step, and give the handoff.';
    return $action if $tool =~ /\Amcp__.*(?:merge_?pull_?request|pull_?request_?auto_?merge
        |create_?pull_?request|push_files|create_or_update_file|delete_file)/xi;
    return unless defined $command && !ref $command;

    # The options before the name of an action, also with a value.
    my $value = qr/(?:"[^"]*"|'[^']*'|[^\s;|&]+)/;
    my $options = qr/(?:\s+(?:-[CcR]\s*$value|--(?:repo|git-dir|work-tree)\s+$value|-$value))*/;
    return $action if $command =~ /\bgit$options\s+push\b/
        || $command =~ /\bgh$options\s+pr$options\s+(?:merge|create)\b/
        || $command =~ /\bgh$options\s+release$options\s+(?:create|new|edit|delete|delete-asset|upload)\b/
        || $command =~ /\bgh$options\s+workflow$options\s+run\b/
        || $command =~ /\bgh$options\s+api\b[^\n;|&]*\s(?:-X|--method)[\s=]*["']?(?:POST|PUT|PATCH|DELETE)\b/i;

    # The start of a command, also after another one, in quotes, or after a word such as `sh`.
    my $start = qr/(?:\A|[;&|({`"'\n])\s*(?:(?:env|exec|time|nohup|sudo|sh|bash|zsh|\w+=$value)\s+)*/;
    return 'Koba makes the sessions and the tabs of a ticket. Work without Rex.'
        if $command =~ m{$start(?:[^\s;|&"']*/)?rex(?:\s|\z)};
    open(my $in, '<:encoding(UTF-8)', dirname($0) . '/refused') or return;
    local $/ = "\n";
    while (my $program = <$in>) {
        my @words = split ' ', $program or next;
        $words[0] =~ s{\A\./}{};
        my $text = join '\s+', map { quotemeta } @words;
        return $action if $command =~ m{$start(?:\./)?$text(?![\w./:-])};
    }
    return;
}

# The time of a text such as "resets 3:45pm", "resets Mon 12am", or "resets Jan 3, 3pm (Europe/Paris)".
# No hook gives it as a number.
sub resets {
    my ($when) = $_[0] =~ /\bresets?\s+(?:at\s+)?([^\n]{1,60})/i or return;
    my ($hour, $minute, $half) = $when =~ /\b(\d{1,2})(?::(\d\d))?\s*([ap])m\b/i or return;
    $hour = $hour % 12 + (lc $half eq 'p' ? 12 : 0);
    my ($day) = $when =~ /\b(sun|mon|tue|wed|thu|fri|sat)/i;
    my ($month, $date) = $when =~ /\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})\b/i;
    local $ENV{TZ} = $1 if $when =~ m{\(([A-Za-z_]+(?:/[\w+-]+)*)\)} && -e "/usr/share/zoneinfo/$1";
    POSIX::tzset();
    for my $later (0 .. 31) {
        my @day = localtime(time + $later * 86_400);
        next if $day && lc $day ne (qw(sun mon tue wed thu fri sat))[$day[6]];
        next if $month && (lc $month ne (qw(jan feb mar apr may jun jul aug sep oct nov dec))[$day[4]] || $date != $day[3]);
        my $at = POSIX::mktime(0, $minute // 0, $hour, @day[3, 4, 5], 0, 0, -1);
        return $at if $at > time - 60;
    }
    return;
}

sub utf8 { my $text = shift; utf8::decode($text); return $text }

# The check of a question. Koba.Work.Question does the same one, with the same words.
sub questions {
    my ($path) = @_;
    die "Usage: ask FILE\n" unless defined $path && @_ == 1;
    open(my $in, '<:raw', $path) or die "Koba cannot read $path\n";
    die "The file has more than 16 KB\n" if -s $in > 16 * 1024;
    my $data = eval { local $/; JSON::PP->new->utf8->allow_nonref->decode(scalar <$in>) };
    die "The file is not JSON: $@" if $@;

    my @errors = ref $data eq 'HASH'
        ? list($data->{questions}, 'questions', 1, 4, \&question)
        : 'the file is not an object';
    @errors = sources($data->{questions}) unless @errors;
    die join('', map { "$_\n" } @errors, 'Koba got no question. Correct the file, and call ask again.')
        if @errors;
    return $data->{questions};
}

sub question {
    my ($question, $at) = @_;
    return "$at is not an object" unless ref $question eq 'HASH';
    my $answers = $question->{answers};
    my @sentence = text($question->{question}, "$at.question", 160);
    @sentence = "$at.question does not end with ?"
        if !@sentence && $question->{question} !~ /\?\z/;
    my (%seen, @twice);
    @twice = "$at.answers has a name two times" if grep { $seen{$_}++ } names($answers);
    return (
        @sentence,
        text($question->{why_now}, "$at.why_now", 300),
        list($question->{facts}, "$at.facts", 1, 5, \&fact),
        list($answers, "$at.answers", 2, 4, \&answer),
        @twice,
        recommended($question->{recommended}, "$at.recommended", $answers),
        text($question->{waits}, "$at.waits", 200),
        text($question->{continues}, "$at.continues", 200),
    );
}

sub fact {
    my ($fact, $at) = @_;
    return "$at is not an object" unless ref $fact eq 'HASH';
    my ($file, $url) = @$fact{qw(file url)};
    my @source =
          defined $file && defined $url ? "$at has a file and a url"
        : defined $url  ? text($url, "$at.url", 500)
        : defined $file ? text($file, "$at.file", 300)
        :                 "$at.file is missing";
    if (!@source && defined $file) {
        @source = "$at.file is not a path in the worktree"
            if $file =~ m{\A[/~]} || grep { $_ eq '..' } split m{/}, $file, -1;
    }
    elsif (!@source) {
        @source = "$at.url is not an https address"
            if $url !~ m{\Ahttps://[A-Za-z0-9.-]+(?::[0-9]+)?(?:[/?\#][\x21-\x7e]*)?\z};
    }
    return (text($fact->{text}, "$at.text", 200), @source);
}

sub answer {
    my ($answer, $at) = @_;
    return "$at is not an object" unless ref $answer eq 'HASH';
    my $undo = $answer->{can_undo};
    return (
        text($answer->{name}, "$at.name", 60),
        text($answer->{result}, "$at.result", 200),
        !defined $undo                      ? "$at.can_undo is missing"
        : ref $undo eq ref JSON::PP::true() ? ()
        :                                     "$at.can_undo is not true or false",
    );
}

sub names {
    my ($answers) = @_;
    return unless ref $answers eq 'ARRAY';
    return map { $_->{name} } grep { ref $_ eq 'HASH' && text_value($_->{name}) } @$answers;
}

sub recommended {
    my ($recommended, $at, $answers) = @_;
    return "$at is missing" unless defined $recommended;
    return "$at is not an object" unless ref $recommended eq 'HASH';
    my @name = text($recommended->{answer}, "$at.answer", 60);
    @name = "$at.answer is not the name of an answer"
        if !@name && !grep { $_ eq $recommended->{answer} } names($answers);
    return (@name, text($recommended->{reason}, "$at.reason", 300));
}

sub list {
    my ($values, $at, $min, $max, $check) = @_;
    return "$at is missing" unless defined $values;
    return "$at is not a list" unless ref $values eq 'ARRAY';
    my $size = @$values;
    return "$at has $size parts, and must have $min to $max" if $size < $min || $size > $max;
    return map { $check->($values->[$_], $at . "[$_]") } 0 .. $#$values;
}

sub text {
    my ($value, $at, $max) = @_;
    return "$at is missing" unless defined $value;
    return "$at is not a text" unless text_value($value);
    return "$at is missing" if $value =~ /\A *\z/;
    return "$at has a line break or a control character" if $value =~ /[\x00-\x1f\x7f]/;
    my $size = length $value;
    return "$at has $size characters, and $max is the limit" if $size > $max;
    return;
}

# JSON has numbers, and Perl has only a flag for them.
sub text_value {
    my ($value) = @_;
    return defined $value && !ref $value && B::svref_2object(\$value)->FLAGS & B::SVf_POK();
}

# A file must exist. The same file in a commit that the server has gets this commit, for a link.
sub sources {
    my ($questions) = @_;
    open(my $in, '<', dirname($0) . '/worktree') or return;
    chomp(my $folder = <$in> // '');
    my ($base) = git($folder, 'merge-base', 'HEAD', 'refs/remotes/origin/HEAD');
    ($base) = git($folder, 'merge-base', 'HEAD', 'refs/remotes/origin/main') unless $base;
    my @errors;
    for my $i (0 .. $#$questions) {
        my $facts = $questions->[$i]{facts};
        for my $j (0 .. $#$facts) {
            my $fact = $facts->[$j];
            delete $fact->{commit};
            next unless defined $fact->{file};
            utf8::encode(my $file = $fact->{file});
            if (!-e "$folder/$file") {
                push @errors, "questions[$i].facts[$j].file does not exist in the worktree";
            }
            elsif ($base && git($folder, 'cat-file', '-t', "$base:$file")
                && !git($folder, 'status', '--porcelain', '--', ":(literal)$file")
                && !git($folder, 'diff', '--name-only', $base, 'HEAD', '--', ":(literal)$file"))
            {
                $fact->{commit} = $base;
            }
        }
    }
    return @errors;
}

# The lines that Git gives. An error of Git gives none.
sub git {
    my ($folder, @words) = @_;
    my $pid = open(my $out, '-|') // return;
    if (!$pid) {
        open(STDERR, '>', '/dev/null');
        exec('git', '-C', $folder, @words) or exit 1;
    }
    chomp(my @lines = <$out>);
    close $out;
    return @lines;
}

# The check of a handoff. Koba.Work.Handoff does the same one, with the same words.
sub handoff {
    my ($path) = @_;
    die "Usage: handoff FILE\n" unless defined $path && @_ == 1;
    open(my $in, '<:raw', $path) or die "Koba cannot read $path\n";
    my $text = do { local $/; <$in> } // '';
    my $step = 0;
    if (open(my $number, '<', dirname($0) . '/step-number')) { $step = (<$number> // 0) + 0 }
    my $data = eval { JSON::PP->new->utf8->allow_nonref->decode($text) };
    my @errors =
          length $text > 6000 ? 'the file has more than 6,000 bytes'
        : $@                  ? 'the file is not JSON'
        : ref $data ne 'HASH' ? 'the file is not an object'
        :                       handoff_errors($data, $step);
    die join('', map { "$_\n" } @errors,
        'Koba got no handoff. Correct the file, and call handoff again.') if @errors;
    return $data;
}

# A program cannot correct its handoff, so a wrong one makes the step fail.
sub program {
    my ($path) = @_;
    die "Usage: program FILE\n" unless defined $path && @_ == 1;
    open(my $in, '<:raw', $path) or die "Koba cannot read $path\n";
    my $result = JSON::PP->new->utf8->decode(do { local $/; <$in> });
    my $data = $result->{handoff};
    my @errors = ref $data ne 'HASH' ? 'the file is not an object'
        : length JSON::PP->new->utf8->encode($data) > 6000 ? 'the file has more than 6,000 bytes'
        : handoff_errors($data, $result->{step} // 0);
    if (@errors) {
        my $text = "The handoff of the program is wrong: $errors[0]";
        $result->{status} ||= 1;
        $result->{handoff} = { result => 'failed', summary => $text };
        print "$text\n";
        $wrong = 1;
    }
    return $result;
}

sub handoff_errors {
    my ($data, $step) = @_;
    my @results = qw(done nothing_to_do changes_needed failed);
    my $result = $data->{result};
    my @errors =
          !defined $result ? 'result is missing'
        : text_value($result) && $result eq 'changes_needed' && $step != 10
                           ? 'result can be changes_needed only in step 10'
        : !(text_value($result) && grep { $_ eq $result } @results)
                           ? 'result is not one of ' . join(', ', @results)
        :                    ();
    my @summary = text($data->{summary}, 'summary', 400);
    if (!@summary) {
        utf8::encode(my $bytes = $data->{summary});
        @summary = 'summary has more than 400 bytes' if length $bytes > 400;
    }
    push @errors, @summary,
        some($data, 'decisions', 20, sub {
            my ($value, $at) = @_;
            return "$at is not an object" unless ref $value eq 'HASH';
            return (text($value->{text}, "$at.text", 300), text($value->{reason}, "$at.reason", 300),
                some($value, 'options', 4, sub { text(@_, 200) }, "$at."),
                some($value, 'evidence', 5, sub { text(@_, 200) }, "$at."));
        }),
        some($data, 'files', 100, \&worktree_file),
        some($data, 'evidence', 40, sub {
            my ($value, $at) = @_;
            return "$at is not an object" unless ref $value eq 'HASH';
            my @kinds = grep { defined $value->{$_} } qw(test command text);
            return (
                defined $value->{criterion} ? identifier($value->{criterion}, "$at.criterion") : (),
                @kinds != 1 ? "$at does not have exactly one of test, command, and text"
                : $kinds[0] eq 'test' ? worktree_file($value->{test}, "$at.test")
                :                       text($value->{ $kinds[0] }, "$at.$kinds[0]", 300));
        }),
        some($data, 'criteria', 40, sub {
            my ($value, $at) = @_;
            return "$at is not an object" unless ref $value eq 'HASH';
            return (identifier($value->{id}, "$at.id"), text($value->{text}, "$at.text", 300),
                defined $value->{owner} ? flag($value->{owner}, "$at.owner") : ());
        }),
        some($data, 'findings', 20, sub {
            my ($value, $at) = @_;
            return "$at is not an object" unless ref $value eq 'HASH';
            return (text($value->{text}, "$at.text", 300),
                defined $value->{file} ? worktree_file($value->{file}, "$at.file") : (),
                flag($value->{open}, "$at.open"));
        });
    if (defined(my $change = $data->{data})) {
        push @errors, ref $change ne 'HASH' ? 'data is not an object' : (
            flag($change->{destroys}, 'data.destroys'),
            defined $change->{way_back} ? text($change->{way_back}, 'data.way_back', 300) : ());
    }
    return (@errors, handoff_questions($data));
}

sub handoff_questions {
    my ($data) = @_;
    return unless exists $data->{questions};
    my $questions = $data->{questions};
    return if ref $questions eq 'ARRAY' && !@$questions;
    my @errors = list($questions, 'questions', 1, 4, \&question);
    return @errors if @errors;
    my @reasons = qw(release_without_evidence destroys_data cost_or_public product_choice);
    for my $i (0 .. $#$questions) {
        my ($reason, $step) = @{ $questions->[$i] }{qw(reason needed_step)};
        push @errors, "questions[$i].reason is not one of " . join(', ', @reasons)
            . '. Decide by yourself.'
            unless text_value($reason) && grep { $_ eq $reason } @reasons;
        push @errors, "questions[$i].needed_step is not a number from 1 to 20"
            unless defined $step && !ref $step && !text_value($step) && $step =~ /\A(?:[1-9]|1\d|20)\z/;
    }
    return @errors;
}

sub some {
    my ($data, $name, $max, $check, $before) = @_;
    return unless exists $data->{$name};
    my $at = ($before // '') . $name;
    return if $before && !defined $data->{$name};
    return "$at is not a list" unless ref $data->{$name} eq 'ARRAY';
    return list($data->{$name}, $at, 0, $max, $check);
}

sub worktree_file {
    my ($value, $at) = @_;
    my @errors = text($value, $at, 300);
    return @errors if @errors;
    return "$at is not a path in the worktree"
        if $value =~ m{\A[/~]} || grep { $_ eq '..' } split m{/}, $value, -1;
    return;
}

sub identifier {
    my ($value, $at) = @_;
    my @errors = text($value, $at, 40);
    return @errors if @errors;
    return $value =~ /\A[A-Za-z0-9][A-Za-z0-9._-]*\z/ ? () : "$at is not an identifier";
}

sub flag {
    my ($value, $at) = @_;
    return "$at is missing" unless defined $value;
    return ref $value eq ref JSON::PP::true() ? () : "$at is not true or false";
}
