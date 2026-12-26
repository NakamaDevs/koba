# Runs the Claude session of one step, shows its stream as text, and gives its result to Koba. See
# docs/specs/k23-steps-to-the-end.md.
#
#   perl claude.pl rex|headless ID start|resume NAME CLONE
#
# Its folder has prompt, schema.json, settings.json, and event.pl. It works in the worktree. On Rex it
# waits for a message after a turn without a result, and each line of the terminal is one message.
use strict;
use warnings;
use Cwd qw(getcwd);
use File::Basename;
use JSON::PP;
use POSIX qw(WNOHANG);

my ($place, $id, $how, $name, $clone) = @ARGV;
my $run  = dirname(__FILE__);
my $json = JSON::PP->new->utf8;
# After these errors the same conversation goes on. Koba.Work.Outcome has the same list.
my %again = map { $_ => 1 } qw(rate_limit overloaded server_error unknown);
# Koba.Work.Outcome ends the attempt after so many errors, or after two turns without a result.
my ($errors, $missing) = (0, 0);
my ($plain, $resets, $error, $result, $worked);

umask 077;
$| = 1;
binmode(STDOUT, ':encoding(UTF-8)');

if (!trusted()) {
    my $text = "The owner did not say yet that Claude Code can trust this repository. Run `claude` one "
        . "time in $clone, and answer its question. Then go on.";
    utf8::decode($text);
    give({ error => 'not_trusted', text => $text });
    show("$text\n");
    exit 1;
}

while (1) {
    my $given = turn();
    # Koba can write the next message as soon as it has the line, and older keys must not mix with it.
    POSIX::tcflush(0, POSIX::TCIFLUSH()) if $place eq 'rex' && -t STDIN;
    give($given);
    farewell(), exit 0 if $given->{handoff};
    exit 1 if $place ne 'rex';

    if ($given->{error}) {
        $errors = $worked ? 1 : $errors + 1;
        exit 1 if !$again{ $given->{error} } || $errors >= 12;
    }
    else { exit 1 if ++$missing >= 2 }

    show("\nKoba writes the next message here.\n");
    my $message;
    do { $message = <STDIN> // exit 1 } until $message =~ /\S/;
    open(my $out, '>:raw', "$run/prompt") or die "Koba cannot write the message\n";
    print $out $message;
    close $out;
    $how = 'resume';
}

# One turn, until its program ended. The next step uses the same worktree.
sub turn {
    ($plain, $resets, $error, $result, $worked) = ('', undef, undef, undef, 0);
    open(my $file, '<:raw', "$run/schema.json") or die "Koba has no schema for this step\n";
    my $schema = do { local $/; <$file> };
    my @command = ('claude', '--print', ($how eq 'start' ? '--session-id' : '--resume'), $id,
        '--settings', "$run/settings.json", '--name', $name, '--output-format', 'stream-json',
        '--verbose', '--json-schema', $schema, '--permission-mode', 'auto',
        '--permission-prompts', 'none');

    pipe(my $from, my $to) or die "no pipe: $!\n";
    my $pid = fork() // die "no process: $!\n";
    if ($pid == 0) {
        open(STDIN,  '<', "$run/prompt") or POSIX::_exit(126);
        open(STDOUT, '>&', $to)          or POSIX::_exit(126);
        open(STDERR, '>&', $to)          or POSIX::_exit(126);
        { no warnings; exec @command; }
        POSIX::_exit(127);
    }
    close $to;

    my ($buffer, $status) = ('');
    while (1) {
        my $ready = '';
        vec($ready, fileno($from), 1) = 1;
        if (select($ready, undef, undef, 0.2) > 0) {
            last unless sysread($from, $buffer, 65_536, length $buffer);
            while ((my $end = index($buffer, "\n")) >= 0) {
                line(substr($buffer, 0, $end));
                substr($buffer, 0, $end + 1) = '';
            }
        }
        # A server that a tool started can hold the pipe open after the end of Claude Code.
        elsif (defined $status) { last }
        $status = $? if !defined $status && waitpid($pid, WNOHANG) == $pid;
    }
    line($buffer) if length $buffer;
    if (!defined $status) { waitpid($pid, 0); $status = $? }
    return given($status & 127 ? 128 + ($status & 127) : $status >> 8);
}

# What the turn gives. No error and no handoff means that the agent forgot its result.
sub given {
    my ($status) = @_;
    if (!$result) {
        (my $text = substr($plain, -500)) =~ s/\A\s+|\s+\z//g;
        utf8::decode($text);
        $text = "Claude Code ended with the status $status and without a result. $text";
        return { error => 'ended', text => $text };
    }
    my %given = (
        text    => first($result->{result}, @{ $result->{errors} || [] }),
        cost    => $result->{total_cost_usd},
        seconds => int(($result->{duration_ms} // 0) / 1000),
    );
    if ($result->{is_error}) {
        $given{error}  = $error // 'session';
        $given{resets} = $resets if $resets;
    }
    elsif (ref $result->{structured_output} eq 'HASH') {
        $given{handoff} = $result->{structured_output};
        $given{text}    = first($given{handoff}{summary});
    }
    return \%given;
}

sub first { return (grep { defined && !ref && length } @_, '')[0] }

sub line {
    my ($line) = @_;
    my $data = $line =~ /^\{/ && result_of_tool($line) ? eval { $json->decode($line) } : undef;
    if ($line !~ /^\{/) {
        $plain = substr("$plain$line\n", -4000);
        utf8::decode($line);
        return show("$line\n");
    }
    return unless ref $data eq 'HASH';
    my ($type, $sub) = map { $_ // '' } @$data{qw(type subtype)};

    if ($type eq 'result') { $result = $data }
    elsif ($type eq 'rate_limit_event') {
        my $info = $data->{rate_limit_info} || {};
        $resets = ($info->{status} // '') eq 'rejected' && ($info->{resetsAt} // '') =~ /\A(\d+)/
            ? $1 + 0 : undef;
    }
    elsif ($type eq 'system' && $sub eq 'api_retry') {
        my $text = sprintf 'Claude does not answer (%s). Try %s of %s.',
            map { $_ // '?' } @$data{qw(error attempt max_retries)};
        show("$text\n");
        note('retry', $text);
    }
    elsif ($type eq 'assistant' || $type eq 'user') { message($data, $type) }
}

# The result of a tool can be a full file, and only an error of it goes to the terminal.
sub result_of_tool { return $_[0] !~ /^\{"type":"user"/ || $_[0] =~ /"is_error":\s*true/ }

sub message {
    my ($data, $type) = @_;
    my $inside = $data->{parent_tool_use_id};
    $error = $data->{error} if $data->{error} && !$inside;
    my $parts = ref $data->{message} eq 'HASH' ? $data->{message}{content} : undef;
    for my $part (ref $parts eq 'ARRAY' ? grep { ref eq 'HASH' } @$parts : ()) {
        my $kind = $part->{type} // '';
        if ($type eq 'assistant' && $kind eq 'text' && !$inside && !$data->{error}) {
            my $text = first($part->{text});
            next unless $text =~ /\S/;
            show("\n$text\n");
            note('say', $text);
        }
        elsif ($kind eq 'tool_use') {
            $worked = 1;
            next if ($part->{name} // '') eq 'StructuredOutput';
            my $input = ref $part->{input} eq 'HASH' ? $part->{input} : {};
            my $target = first(@$input{qw(command file_path pattern url query description)});
            one($inside ? '    ' : '', "\x{2192} $part->{name} $target");
        }
        elsif ($kind eq 'tool_result' && $part->{is_error}) {
            my $content = $part->{content};
            $content = join ' ', map { ref eq 'HASH' ? $_->{text} // '' : '' } @$content
                if ref $content eq 'ARRAY';
            one('  ', "\x{2717} " . ($content // ''));
        }
    }
}

sub one {
    my ($before, $text) = @_;
    $text =~ s/\s+/ /g;
    show($before . substr($text, 0, 300) . "\n");
}

sub farewell {
    my $handoff = $result->{structured_output};
    show("\nResult: " . first($handoff->{result}) . '. ' . first($handoff->{summary}) . "\n");
    for my $decision (ref $handoff->{decisions} eq 'ARRAY' ? @{ $handoff->{decisions} } : ()) {
        show('Decision: ' . first($decision->{text}) . "\n") if ref $decision eq 'HASH';
    }
    my $seconds = int(($result->{duration_ms} // 0) / 1000);
    show(sprintf "%d min %02d s, %.2f dollars\n", $seconds / 60, $seconds % 60,
        $result->{total_cost_usd} // 0);
    show("To continue this conversation: claude --resume $id\n");
}

# Claude Code does not ask for the trust with --print, but only the owner can give it.
sub trusted {
    my $file = ($ENV{CLAUDE_CONFIG_DIR} // $ENV{HOME} // '') . '/.claude.json';
    open(my $in, '<:raw', $file) or return 0;
    my $data = eval { local $/; $json->decode(<$in>) };
    my $projects = ref $data eq 'HASH' ? $data->{projects} : undef;
    return 0 unless ref $projects eq 'HASH';
    for my $at (getcwd(), $clone) {
        utf8::decode($at);
        while (1) {
            my $project = $projects->{$at};
            return 1 if ref $project eq 'HASH' && $project->{hasTrustDialogAccepted};
            last if $at eq dirname($at);
            $at = dirname($at);
        }
    }
    return 0;
}

sub note {
    my ($kind, $text) = @_;
    utf8::encode($text = substr($text, 0, 4000));
    system($^X, "$run/event.pl", $kind, $text);
}

sub give {
    open(my $out, '>:raw', "$run/result.json") or die "Koba cannot write the result\n";
    print $out $json->encode($_[0]);
    close $out;
    system($^X, "$run/event.pl", 'result', "$run/result.json");
}

# Control characters can change the terminal, and marks of direction can hide a text.
sub show {
    my ($text) = @_;
    $text =~ s/[^\P{Cc}\n\t]//g;
    $text =~ s/[\x{200e}\x{200f}\x{202a}-\x{202e}\x{2066}-\x{2069}]//g;
    print $text;
}
