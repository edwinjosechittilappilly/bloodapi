#!/usr/bin/env perl
use strict;
use warnings;
use POSIX qw(setsid setpgid mkfifo WNOHANG);
use Fcntl qw(O_RDONLY O_WRONLY O_RDWR O_NONBLOCK);
use IO::Select;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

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
    pipe(my $ps, my $stdout) or die "ps pipe: $!\n";
    my $observer = fork();
    defined $observer or die "ps fork: $!\n";
    if (!$observer) {
        close $ps;
        open STDOUT, '>&', $stdout or die "ps stdout: $!\n";
        close $stdout;
        exec 'ps', '-A', '-o', 'pid=', '-o', 'ppid=', '-o', 'pgid=', '-o', 'stat='
            or die "ps exec: $!\n";
    }
    close $stdout;
    my $ready = IO::Select->new($ps);
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 2;
    my $abort = sub {
        kill 'KILL', $observer;
        waitpid($observer, WNOHANG);
        die $_[0];
    };
    my $output = '';
    while (1) {
        my $remaining = $deadline - clock_gettime(CLOCK_MONOTONIC);
        $abort->("ps timed out after 2s\n") if $remaining <= 0;
        next unless $ready->can_read($remaining);
        my $n = sysread($ps, my $chunk, 8192);
        if (!defined $n) {
            next if $!{EINTR};
            $abort->("ps read: $!\n");
        }
        last if $n == 0;
        $output .= $chunk;
    }
    close $ps;
    # EOF is not process exit. Keep the same deadline when reaping the observer.
    while (1) {
        my $done = waitpid($observer, WNOHANG);
        if ($done == $observer) {
            $? == 0 or die "ps failed\n";
            last;
        }
        die "ps wait: $!\n" if $done < 0 && !$!{EINTR};
        my $remaining = $deadline - clock_gettime(CLOCK_MONOTONIC);
        $abort->("ps timed out after 2s\n") if $remaining <= 0;
        select undef, undef, undef, ($remaining < 0.05 ? $remaining : 0.05);
    }
    my (%parent, %group, %state);
    for (split /\n/, $output) {
        my ($process, $ppid, $pgid, $state) = /^\s*(\d+)\s+(\d+)\s+(\d+)\s+(\S+)\s*$/ or next;
        $parent{$process} = $ppid;
        $group{$process} = $pgid;
        $state{$process} = $state;
    }
    exists $parent{$$} or die "ps omitted supervisor\n";
    return (\%parent, \%group, \%state);
}
sub group_alive {
    my ($pgid) = @_;
    my (undef, $groups, $states) = processes();
    for my $process (keys %$groups) {
        return 1 if $groups->{$process} == $pgid && $states->{$process} !~ /^Z/;
    }
    return 0;
}
sub wait_group_quiet {
    my ($pgid, $seconds) = @_;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    while (group_alive($pgid)) {
        my $remaining = $deadline - clock_gettime(CLOCK_MONOTONIC);
        return 0 if $remaining <= 0;
        select undef, undef, undef, ($remaining < 0.05 ? $remaining : 0.05);
    }
    return 1;
}
my $cleanup_failed = 0;
my $cleanup_ok = eval {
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
        wait_group_quiet($pid, $ENV{BLOODAPI_SUPERVISOR_GRACE} // 1);
    }
    if (%anchored && !$cleanup_failed) {
        for my $pgid (keys %anchored) {
            if (!send_anchor($anchored{$pgid}, 'K') && group_alive($pgid)) {
                warn "producer group anchor unavailable: $anchored{$pgid}\n";
                $cleanup_failed = 1;
            }
        }
        for my $pgid (keys %anchored) {
            unless (wait_group_quiet($pgid, 3)) {
                warn "FAIL producer group $pgid survived anchor teardown\n";
                $cleanup_failed = 1;
            }
        }
    } elsif ($cleanup_failed) {
        for my $pgid (keys %anchored) {
            warn "FAIL producer group $pgid survived anchor teardown\n" if group_alive($pgid);
        }
    }
    # A snapshot or FIFO name alone is not evidence that a PID still belongs
    # to this replay. Recheck its original contiguous ancestry before use.
    my $verified = sub {
        my ($process, $expected_group) = @_;
        return 0 if $reaped;
        my ($current, $current_group, $state) = processes();
        return 0 unless defined $current->{$pid} && $current->{$pid} == $$;
        return 0 unless defined $state->{$process} && $state->{$process} !~ /^Z/;
        return 0 if defined($expected_group) &&
            (!defined($current_group->{$process}) || $current_group->{$process} != $expected_group);
        while ($process != $pid) {
            return 0 unless defined $current->{$process} && defined $parents->{$process}
                && $current->{$process} == $parents->{$process};
            $process = $parents->{$process};
        }
        return 1;
    };
    if ($cleanup_failed) {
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
        my %group_depth;
        for my $process (keys %owned) {
            my $pgid = $groups_by_pid->{$process};
            next unless defined $pgid;
            $group_depth{$pgid} = $depth{$process}
                if !defined($group_depth{$pgid}) || $depth{$process} > $group_depth{$pgid};
        }
        for my $pgid (sort { ($group_depth{$b} // 0) <=> ($group_depth{$a} // 0) } keys %groups) {
            next if $anchored{$pgid} || !group_alive($pgid);
            my $owned_group = $pgid == $pid && !$reaped;
            unless ($owned_group) {
                for my $process (keys %owned) {
                    next unless defined $groups_by_pid->{$process} && $groups_by_pid->{$process} == $pgid;
                    if ($verified->($process, $pgid)) { $owned_group = 1; last }
                }
            }
            if ($owned_group) {
                kill 'KILL', -$pgid;
            } else {
                warn "FAIL could not verify ownership of live process group $pgid\n";
                $cleanup_failed = 1;
            }
        }
        for my $pgid (keys %groups) {
            next if $anchored{$pgid};
            unless (wait_group_quiet($pgid, 3)) {
                warn "FAIL replay process group $pgid survived teardown\n";
                $cleanup_failed = 1;
            }
        }
    }
}
1;
};
unless ($cleanup_ok) {
    my $error = $@ || "unknown process observation failure\n";
    warn "FAIL process observation: $error";
    warn "FAIL detached descendants cannot be verified without process observations\n";
    $cleanup_failed = 1;
    for my $path (@anchors) {
        warn "producer group anchor unavailable: $path\n" unless send_anchor($path, 'K');
    }
    unless ($reaped) {
        my $sent = kill 'KILL', -$pid;
        kill 'KILL', $pid unless $sent;
    }
}
unless ($reaped) {
    my $child_lost = 0;
    for (1..60) {
        my $done = waitpid($pid, WNOHANG);
        if ($done == $pid) { $status = $?; $reaped = 1; last }
        if ($done < 0 && !$!{EINTR}) { $child_lost = 1; last }
        select undef, undef, undef, 0.05;
    }
    unless ($reaped) {
        kill 'KILL', $pid unless $child_lost;
        for (1..60) {
            last if $child_lost;
            my $done = waitpid($pid, WNOHANG);
            if ($done == $pid) { $status = $?; $reaped = 1; last }
            if ($done < 0 && !$!{EINTR}) { $child_lost = 1; last }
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
