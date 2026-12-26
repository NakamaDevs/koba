# Runs a model of Koba in a terminal, and shows its stream as text. See
# docs/specs/k20-models-in-rex.md.
#
#   perl session.pl FOLDER
#
# The folder has request.json and input.txt. This program writes the answer to `output`, and
# then the exit status to `status`. The model ends with this program, because run.pl looks at
# the pipe between them.
use strict;
use warnings;
use File::Basename;
use JSON::PP;
use POSIX qw(WNOHANG);

my $folder  = $ARGV[0];
my $json    = JSON::PP->new->utf8;
my $longest = 20_000;

umask 077;
$| = 1;
binmode(STDOUT, ':encoding(UTF-8)');

open(my $file, '<', "$folder/request.json") or die "Koba has no request in this folder\n";
my $request = $json->decode(do { local $/; <$file> });
close $file;

# The shell of the owner has keys. The model gets only the variables that Koba permits.
my %keep = map { $_ => 1 } @{ $request->{keep} };
delete @ENV{ grep { !$keep{$_} } keys %ENV };

my ($name, @arguments) = map { bytes($_) } @{ $request->{command} };
my ($program) = grep { -f && -x _ } map { "$_/$name" } split(/:/, $ENV{PATH} // '');

show("Koba: $request->{name}\nText that you type here does not go to the model.\n\n");
finish("$name is not installed", 127) unless $program;
chdir(bytes($request->{cd})) or finish('Koba cannot open the folder of the work', 126);

pipe(my $from, my $to)   or finish("no pipe: $!", 126);
pipe(my $held, my $hold) or finish("no pipe: $!", 126);
my $pid = fork() // finish("no process: $!", 126);

if ($pid == 0) {
    # Without this terminal, a key or its end does not reach the model, and run.pl can end it.
    POSIX::setsid();
    open(STDIN,  '<&', $held) or POSIX::_exit(126);
    open(STDOUT, '>&', $to)   or POSIX::_exit(126);
    open(STDERR, '>&', $to)   or POSIX::_exit(126);
    { no warnings; exec($^X, dirname(__FILE__) . '/../run.pl', $request->{limit}, "$folder/input.txt", $program, @arguments); }
    POSIX::_exit(126);
}
close $to;
close $held;

my ($buffer, $plain, $result, $status, $open) = ('', '', undef, undef, 0);
my $looked = 0;

while (1) {
    if (time != $looked) {
        $looked = time;
        exit 0 unless -e "$folder/request.json" && kill(0, $request->{koba});
    }

    my $ready = '';
    vec($ready, fileno($from), 1) = 1;

    if (select($ready, undef, undef, 0.2) > 0) {
        last unless sysread($from, $buffer, 65_536, length $buffer);

        while ((my $end = index($buffer, "\n")) >= 0) {
            line(substr($buffer, 0, $end));
            substr($buffer, 0, $end + 1) = '';
        }
    }
    elsif (defined $status) {
        last;
    }

    $status = $? if !defined $status && waitpid($pid, WNOHANG) == $pid;
}

line($buffer) if length $buffer;

if (!defined $status) {
    waitpid($pid, 0);
    $status = $?;
}

finish($result // $plain, $status & 127 ? 128 + ($status & 127) : $status >> 8);

sub line {
    my ($line) = @_;

    if ($line !~ /^\{/) {
        $plain .= "$line\n";
        $plain = substr($plain, -$longest) if length $plain > $longest;
        utf8::decode($line);
        return show("$line\n");
    }

    # The result of a tool can be a full file. It is long, and it does not go to the terminal.
    return if $line =~ /^\{"type":"user"/;
    my $data = eval { $json->decode($line) };
    return unless ref $data eq 'HASH';
    my $type = $data->{type} // '';

    if ($type eq 'result') {
        $result = "$line\n";
    }
    elsif ($type eq 'stream_event') {
        my $event = $data->{event} || {};
        my $kind  = $event->{type} // '';

        if ($kind eq 'content_block_delta' && ($event->{delta}{type} // '') eq 'text_delta') {
            show($event->{delta}{text} // '');
            $open = 1;
        }
        elsif ($kind eq 'content_block_stop' && $open) {
            show("\n");
            $open = 0;
        }
    }
    elsif ($type eq 'assistant' && ref $data->{message}{content} eq 'ARRAY') {
        for my $part (@{ $data->{message}{content} }) {
            next unless ($part->{type} // '') eq 'tool_use';
            my $input = ref $part->{input} eq 'HASH' ? $part->{input} : {};
            my @target = grep { defined && !ref } @$input{qw(file_path pattern path)};
            my $text = join ' ', $part->{name} // '', @target;
            $text =~ s/\s+/ /g;
            show("\x{2192} " . substr($text, 0, 300) . "\n");
        }
    }
}

# Control characters can change the terminal, and marks of direction can hide a text.
sub show {
    my ($text) = @_;
    $text =~ s/[^\P{Cc}\n\t]//g;
    $text =~ s/[\x{200e}\x{200f}\x{202a}-\x{202e}\x{2066}-\x{2069}]//g;
    print $text;
}

# Koba reads the answer when `status` exists, so this file comes last and complete.
sub finish {
    my ($output, $code) = @_;
    put('output', $output);
    put('status.new', $code);
    rename("$folder/status.new", "$folder/status");
    exit 0;
}

sub put {
    my ($name, $text) = @_;
    open(my $out, '>', "$folder/$name") or exit 0;
    print $out $text;
    close $out;
}

sub bytes { my $text = shift; utf8::encode($text); return $text }
