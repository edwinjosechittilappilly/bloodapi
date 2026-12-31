#!/usr/bin/env perl
use strict;
use warnings;
use POSIX qw(setsid setpgid mkfifo WNOHANG);
use Fcntl qw(O_RDONLY O_WRONLY O_RDWR O_NONBLOCK);
use IO::Select;
 
sub send_anchor {
    my ($path, $command) = @_;
    return 0 unless -p $path;
    sysopen(my $pipe, $path, O_WRONLY | O_NONBLOCK) or return 0;
    my $sent = syswrite($pipe, $command);
    close $pipe;
    return defined $sent && $sent == 1;
}
 
if (@ARGV && $ARGV[0] eq '--anchor') {
    shift @ARGV;
    my ($group, $dir) = @ARGV;
    defined $dir && $group =~ /^\d+$/ or die "Usage: supervise.pl --anchor PGID DIRECTORY\n";
    setpgid(0, $group) == 0 or die "setpgid: $!\n";
    $SIG{TERM} = 'IGNORE';
    my $path = "$dir/$group.$$";
    my $temporary = "$path.tmp";
    mkfifo($temporary, 0600) == 0 or die "mkfifo: $!\n";
    sysopen(my $pipe, $temporary, O_RDWR | O_NONBLOCK) or die "open FIFO: $!\n";
    rename $temporary, $path or die "register FIFO: $!\n";
    my $ready = IO::Select->new($pipe);
    my $terminated = 0;
    while ($ready->can_read) {
        my $n = sysread($pipe, my $commands, 64);
        next unless defined $n && $n;
        for my $command (split //, $commands) {
            if ($command eq 'T' && !$terminated) { $terminated = 1; kill 'TERM', -$group }
            if ($command eq 'K') { kill 'KILL', -$group }
            if ($command eq 'Q') { unlink $path; exit 0 }
        }
    }
    die "anchor FIFO failed\n";
}
if (@ARGV && $ARGV[0] eq '--release') {
    shift @ARGV;
    my ($path, $command) = @ARGV;
    defined $command && $command =~ /^[QK]$/ or die "Usage: supervise.pl --release FIFO Q|K\n";
    exit(send_anchor($path, $command) ? 0 : 1);
}
 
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
my @anchors;
if (defined $ENV{BLOODAPI_GROUP_REGISTRY}) {
    my $dir = $ENV{BLOODAPI_GROUP_REGISTRY};
    opendir(my $entries, $dir) or die "open group registry: $!\n";
    @anchors = map { "$dir/$_" } grep { /^\d+\.\d+$/ } readdir $entries;
    closedir $entries;
}
if ($signal || @anchors || kill 0, -$pid) {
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
    my (%anchored, %signalled);
    for my $path (@anchors) {
        next unless $path =~ m{/(\d+)\.\d+$} && -p $path;
        my $pgid = $1;
        $anchored{$pgid} = $path;
        warn "producer group anchor unavailable: $path\n" unless send_anchor($path, 'T');
    }
    for my $pgid (keys %groups) {
        $signalled{$pgid} = $anchored{$pgid} ? 1 : kill 'TERM', -$pgid;
    }
    for my $process (keys %owned) {
        next if $reaped && $process == $pid;
        my $pgid = $group{$process} // ($process == $pid ? $pid : 0);
        kill 'TERM', $process unless $anchored{$pgid} || $signalled{$pgid};
    }
    select undef, undef, undef, ($ENV{BLOODAPI_SUPERVISOR_GRACE} // 1);
    %signalled = ();
    for my $pgid (keys %anchored) {
        warn "producer group anchor unavailable: $anchored{$pgid}\n"
            unless send_anchor($anchored{$pgid}, 'K');
    }
    for my $pgid (keys %groups) {
        $signalled{$pgid} = $anchored{$pgid} ? 1 : kill 'KILL', -$pgid;
    }
    for my $process (keys %owned) {
        next if $reaped && $process == $pid;
        my $pgid = $group{$process} // ($process == $pid ? $pid : 0);
        kill 'KILL', $process unless $anchored{$pgid} || $signalled{$pgid};
    }
}
waitpid($pid, 0) unless $reaped;
if ($signal) {
    warn "FAIL timed out after ${seconds}s: @ARGV\n" if $signal == 14;
    exit 128 + $signal;
}
exit($status & 127 ? 128 + ($status & 127) : $status >> 8);
