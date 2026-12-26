# Runs a program for Koba, with a time limit. The program and its children end when the
# limit passes, or when Koba closes the input of this script (also when Koba itself ends).
#
#   perl run.pl SECONDS INPUT_FILE PROGRAM [ARGUMENTS]
use strict;
use warnings;
use POSIX qw(WNOHANG);

my ($limit, $input, @command) = @ARGV;

my $pid = fork();
die "no process: $!" unless defined $pid;

if ($pid == 0) {
    setpgrp(0, 0);
    open(STDIN, '<', $input) or exit 126;
    open(STDERR, '>&', \*STDOUT);
    { no warnings; exec { $command[0] } @command; }
    exit 127;
}

# The children can be in other process groups, so look at the whole tree.
sub tree {
    my %children;
    for (`ps -axo pid=,ppid=`) {
        my ($child, $parent) = split;
        push @{ $children{$parent} }, $child;
    }
    my @all = ($pid);
    for (my $i = 0; $i < @all; $i++) { push @all, @{ $children{ $all[$i] } || [] } }
    return @all;
}

sub stop {
    my @all = tree();
    kill 'TERM', -$pid, @all;
    for (1 .. 20) {
        waitpid($pid, WNOHANG);
        last unless kill(0, @all);
        select(undef, undef, undef, 0.1);
    }
    kill 'KILL', -$pid, @all;
    exit $_[0];
}

my $end = time + $limit;

while (1) {
    if (waitpid($pid, WNOHANG) == $pid) {
        my $status = $?;
        kill 'TERM', -$pid;
        exit($status & 127 ? 128 + ($status & 127) : $status >> 8);
    }

    my $ready = '';
    vec($ready, fileno(STDIN), 1) = 1;
    if (select($ready, undef, undef, 0.1) > 0) {
        stop(143) unless sysread(STDIN, my $ignored, 1024);
    }
    stop(124) if time > $end;
}
