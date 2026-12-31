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
    local $SIG{PIPE} = 'IGNORE';
    my $sent = syswrite($pipe, $command);
    close $pipe;
    return defined $sent && $sent == 1;
}

if (@ARGV && $ARGV[0] eq '--anchor') {
    shift @ARGV;
    my ($group, $dir) = @ARGV;
    defined $dir && $group =~ /^\d+$/ or die "Usage: supervise.pl --anchor PGID DIRECTORY\n";
    my $joined = setpgid(0, $group);
    defined($joined) && $joined == 0 or die "setpgid: $!\n";
    $SIG{TERM} = 'IGNORE';
    my $path = "$dir/$group.$$";
    my $temporary = "$path.tmp";
    my $created = mkfifo($temporary, 0600);
    defined($created) && $created == 0 or die "mkfifo: $!\n";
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
sub processes {
    open my $ps, '-|', 'ps', '-A', '-o', 'pid=', '-o', 'ppid=', '-o', 'pgid=', '-o', 'stat='
        or die "ps: $!\n";
    my (%parent, %group, %state);
    while (<$ps>) {
        my ($process, $ppid, $pgid, $state) = /^\s*(\d+)\s+(\d+)\s+(\d+)\s+(\S+)\s*$/ or next;
        $parent{$process} = $ppid;
        $group{$process} = $pgid;
        $state{$process} = $state;
    }
    close $ps or die "ps failed\n";
    return (\%parent, \%group, \%state);
}
sub group_alive {
    my ($pgid) = @_;
    return 0 unless kill 0, -$pgid;
    my (undef, $groups, $states) = processes();
    for my $process (keys %$groups) {
        return 1 if $groups->{$process} == $pgid && $states->{$process} !~ /^Z/;
    }
    return 0;
}
my $cleanup_failed = 0;
if ($signal || @anchors || kill 0, -$pid) {
    my ($parents, $groups_by_pid) = processes();
    my %owned = ($pid => 1);
    my %depth = ($pid => 0);
    my $changed = 1;
    while ($changed) {
        $changed = 0;
        for my $process (keys %$parents) {
            next if $owned{$process} || !$owned{$parents->{$process}};
            $owned{$process} = 1;
            $depth{$process} = $depth{$parents->{$process}} + 1;
            $changed = 1;
        }
    }
    my %groups = ($pid => 1);
    for my $process (keys %owned) {
        my $pgid = $groups_by_pid->{$process};
        $groups{$pgid} = 1 if defined $pgid && $pgid != getpgrp();
    }
    my %anchored;
    for my $path (@anchors) {
        next unless $path =~ m{/(\d+)\.\d+$};
        my $pgid = $1;
        $anchored{$pgid} = $path;
        if (!send_anchor($path, 'T') && group_alive($pgid)) {
            warn "producer group anchor unavailable: $path\n";
            $cleanup_failed = 1;
        }
    }
    # Stop the replay before waiting for producer cleanup. Nested supervisors
    # receive TERM and own teardown of their own child groups.
    if (!$cleanup_failed) {
        my $sent = kill 'TERM', -$pid;
        kill 'TERM', $pid if !$sent && !$reaped;
    }
    if (!$cleanup_failed) {
        my $ticks = int(($ENV{BLOODAPI_SUPERVISOR_GRACE} // 1) / 0.05) + 1;
        while ($ticks-- > 0 && group_alive($pid)) {
            select undef, undef, undef, 0.05;
        }
    }
    if (%anchored && !$cleanup_failed) {
        for my $pgid (keys %anchored) {
            if (!send_anchor($anchored{$pgid}, 'K') && group_alive($pgid)) {
                warn "producer group anchor unavailable: $anchored{$pgid}\n";
                $cleanup_failed = 1;
            }
        }
        for my $pgid (keys %anchored) {
            my $attempts = 60;
            while (group_alive($pgid) && $attempts-- > 0) {
                select undef, undef, undef, 0.05;
            }
            if (group_alive($pgid)) {
                warn "FAIL producer group $pgid survived anchor teardown\n";
                $cleanup_failed = 1;
            }
        }
    } elsif ($cleanup_failed) {
        for my $pgid (keys %anchored) {
            warn "FAIL producer group $pgid survived anchor teardown\n" if group_alive($pgid);
        }
    }
    if ($cleanup_failed) {
        # A closed FIFO is not evidence of ownership. Recheck the entire
        # original ancestry before signalling each still-contiguous descendant.
        my $verified = sub {
            my ($process) = @_;
            return 0 if $reaped;
            my ($current) = processes();
            return 0 unless defined $current->{$pid} && $current->{$pid} == $$;
            while ($process != $pid) {
                return 0 unless defined $current->{$process} && defined $parents->{$process}
                    && $current->{$process} == $parents->{$process};
                $process = $parents->{$process};
            }
            return 1;
        };
        my %has_child;
        for my $process (keys %owned) {
            $has_child{$parents->{$process}} = 1 if defined $parents->{$process};
        }
        my @descending = sort { $depth{$b} <=> $depth{$a} } keys %owned;
        for my $process (@descending) {
            next if $process == $pid || $has_child{$process};
            kill 'TERM', $process if $verified->($process);
        }
        select undef, undef, undef, 0.1;
        for my $process (@descending) {
            kill 'KILL', $process if $verified->($process);
        }
    } else {
        my %signalled;
        for my $pgid (keys %groups) {
            $signalled{$pgid} = $anchored{$pgid} ? 1 : kill 'KILL', -$pgid;
        }
        for my $process (keys %owned) {
            next if $reaped && $process == $pid;
            my $pgid = $groups_by_pid->{$process} // ($process == $pid ? $pid : 0);
            kill 'KILL', $process unless $anchored{$pgid} || $signalled{$pgid};
        }
    }
}
unless ($reaped) {
    for (1..60) {
        my $done = waitpid($pid, WNOHANG);
        if ($done == $pid) { $status = $?; $reaped = 1; last }
        if ($done < 0 && !$!{EINTR}) { last }
        select undef, undef, undef, 0.05;
    }
    unless ($reaped) {
        kill 'KILL', $pid;
        for (1..60) {
            my $done = waitpid($pid, WNOHANG);
            if ($done == $pid) { $status = $?; $reaped = 1; last }
            if ($done < 0 && !$!{EINTR}) { last }
            select undef, undef, undef, 0.05;
        }
        unless ($reaped) {
            warn "FAIL supervisor could not reap child $pid\n";
            $cleanup_failed = 1;
        }
    }
}
if ($signal) {
    warn "FAIL timed out after ${seconds}s: @ARGV\n" if $signal == 14;
    exit($cleanup_failed ? 1 : 128 + $signal);
}
exit($cleanup_failed ? 1 : ($status & 127 ? 128 + ($status & 127) : $status >> 8));
