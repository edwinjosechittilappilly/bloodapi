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
    open my $ps, '-|', 'ps', '-A', '-o', 'pid=', '-o', 'ppid=', '-o', 'pgid='
        or die "ps: $!\n";
    my (%parent, %group);
    while (<$ps>) {
        my ($process, $ppid, $pgid) = /^\s*(\d+)\s+(\d+)\s+(\d+)\s*$/ or next;
        $parent{$process} = $ppid;
        $group{$process} = $pgid;
    }
    close $ps or die "ps failed\n";
    my %owned = ($pid => 1);
    my $changed = 1;
    while ($changed) {
        $changed = 0;
        for my $process (keys %parent) {
            next if $owned{$process} || !$owned{$parent{$process}};
            $owned{$process} = 1;
            $changed = 1;
        }
    }
    my %groups = ($pid => 1);
    for my $process (keys %owned) {
        my $pgid = $group{$process};
        $groups{$pgid} = 1 if defined $pgid && $pgid != getpgrp();
    }
    my %signalled;
    for my $pgid (keys %groups) { $signalled{$pgid} = kill 'TERM', -$pgid }
    for my $process (keys %owned) {
        next if $reaped && $process == $pid;
        my $pgid = $group{$process} // ($process == $pid ? $pid : 0);
        kill 'TERM', $process unless $signalled{$pgid};
    }
    select undef, undef, undef, ($ENV{BLOODAPI_SUPERVISOR_GRACE} // 1);
    %signalled = ();
    for my $pgid (keys %groups) { $signalled{$pgid} = kill 'KILL', -$pgid }
    for my $process (keys %owned) {
        next if $reaped && $process == $pid;
        my $pgid = $group{$process} // ($process == $pid ? $pid : 0);
        kill 'KILL', $process unless $signalled{$pgid};
    }
}
waitpid($pid, 0) unless $reaped;
if ($signal) {
    warn "FAIL timed out after ${seconds}s: @ARGV\n" if $signal == 14;
    exit 128 + $signal;
}
exit($status & 127 ? 128 + ($status & 127) : $status >> 8);
