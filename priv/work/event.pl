# Writes one line for Koba. A hook of Claude Code gives its data on the input.
#
#   perl event.pl            a hook
#   perl event.pl step 7 …   the step that the agent works on
#   perl event.pl note|failed TEXT
use strict;
use warnings;
use JSON::PP;
use File::Basename;
use IO::Socket::INET;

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
