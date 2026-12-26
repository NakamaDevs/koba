# Writes one line for Koba. A hook of Claude Code gives its data on the input.
#
#   perl event.pl            a hook
#   perl event.pl step 7 …   the step that the agent works on
#   perl event.pl ask FILE   questions for the owner, as docs/specs/k21-questions.md says
#   perl event.pl note|failed TEXT
use strict;
use warnings;
use JSON::PP;
use File::Basename;
use IO::Socket::INET;
use B ();

my ($kind, @words) = @ARGV;
my %line = (at => time);
my $answer;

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
    );

    # Only a decision of the owner may stop the work. Each other question gets a no, and the agent
    # finds another way. Without this, the terminal waits for an answer to a strange command.
    my $tool = $data->{tool_name} // '';
    if (($data->{hook_event_name} // '') eq 'PermissionRequest'
        && $tool !~ /^(?:AskUserQuestion|ExitPlanMode)$/
        && ($input->{command} // '') !~ /\bgit\b[^\n;|&]*\bpush\b|\bgh\s+(?:pr\s+(?:merge|create)|release)\b/)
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
                        . 'cannot work without it, stop and ask the owner.',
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

close $file;

# Koba reads the line at once. When Koba is off or busy, it finds the line at its next look.
if (open(my $koba, '<', dirname($0) . '/koba')) {
    my ($port, $id) = split ' ', <$koba> // '';
    my $socket = $port && IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 1);
    print $socket "POST /hooks/agents/$id HTTP/1.1\r\nHost: 127.0.0.1\r\n"
        . "Content-Length: 0\r\nConnection: close\r\n\r\n" if $socket;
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
