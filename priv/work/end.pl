# Ends a program and all its children: first with a request, and after 5 seconds without one.
#
#   perl end.pl PID
use strict;
use warnings;

my ($first) = @ARGV;
die "Usage: end.pl PID\n" unless ($first // '') =~ /\A\d+\z/ && $first > 1;

# The children can be in other process groups, so look at the whole tree.
my %children;
for (`ps -axo pid=,ppid=`) {
    my ($child, $parent) = split;
    push @{ $children{$parent} }, $child;
}
my @all = ($first);
for (my $i = 0; $i < @all; $i++) { push @all, @{ $children{ $all[$i] } || [] } }

kill 'TERM', @all;
for (1 .. 50) {
    exit 0 unless kill 0, @all;
    select(undef, undef, undef, 0.1);
}
kill 'KILL', @all;
