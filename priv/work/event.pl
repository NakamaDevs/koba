# Writes one line for Koba. A hook of Claude Code gives its data on the input.
#
#   perl event.pl            a hook
#   perl event.pl step 7 …   the step that the agent works on
#   perl event.pl note|failed TEXT
use strict;
use warnings;
use JSON::PP;
use File::Basename;

my ($kind, @words) = @ARGV;
my %line = (at => time);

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
}

$line{text} = substr($line{text}, 0, 4000);
open(my $file, '>>', dirname($0) . '/events.jsonl') or exit 0;
syswrite($file, JSON::PP->new->ascii->canonical->encode(\%line) . "\n");

sub utf8 { my $text = shift; utf8::decode($text); return $text }
