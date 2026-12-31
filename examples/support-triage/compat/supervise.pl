#!/usr/bin/env perl
use strict;
use warnings;
use POSIX qw(setsid WNOHANG);

my $seconds = shift @ARGV;
defined $seconds && $seconds =~ /^\d+$/ && @ARGV or die "Usage: supervise.pl SECONDS COMMAND [ARG ...]\n";
my $signal = 0;
$SIG{ALRM} = sub { $signal ||= 14 };
$SIG{HUP} = sub { $signal ||= 1 };
$SIG{INT} = sub { $signal ||= 2 };
$SIG{TERM} = sub { $signal ||= 15 };
my $pid = fork();
defined $pid or die "fork: $!\n";
if (!$pid) {
    setsid() >= 0 or die "setsid: $!\n";
    exec @ARGV or die "exec: $!\n";
}
alarm $seconds if $seconds;
my ($status, $reaped);
while (!$signal) {
    my $done = waitpid($pid, WNOHANG);
    if ($done == $pid) { $status = $?; $reaped = 1; last }
    if ($done < 0) { $!{EINTR} or die "waitpid: $!\n"; }
    select undef, undef, undef, 0.05;
}
alarm 0;
if ($signal || kill 0, -$pid) {
    kill 'TERM', -$pid;
    kill 'TERM', $pid unless $reaped;
    select undef, undef, undef, ($ENV{BLOODAPI_SUPERVISOR_GRACE} // 1);
    kill 'KILL', -$pid;
    kill 'KILL', $pid unless $reaped;
}
waitpid($pid, 0) unless $reaped;
if ($signal) {
    warn "FAIL timed out after ${seconds}s: @ARGV\n" if $signal == 14;
    exit 128 + $signal;
}
exit($status & 127 ? 128 + ($status & 127) : $status >> 8);
