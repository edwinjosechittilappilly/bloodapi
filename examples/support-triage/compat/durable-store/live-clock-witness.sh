#!/bin/bash
# Same-host live monotonic clock and two independent Blood processes, not an adapter.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
version=$(sed -n 's/^[[:space:]]*toolchain: "\([0-9][0-9.]*\)"[[:space:]]*$/\1/p' package.blood)
[ "$version" = 0.0.28 ] || { echo 'unexpected manifest toolchain' >&2; exit 1; }
case $("$BLOOD" --version) in "blood $version "| "blood $version "*) ;; *) echo "requires Blood $version" >&2; exit 1;; esac
umask 077
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-live-clock.XXXXXXXX")
trap 'rm -rf "$d"' EXIT
trap 'exit 1' HUP INT TERM
"$BLOOD" build --frozen durable_live_clock_witness.main -o "$d/proof"
# Perl owns the children and the temporary directory after exec. Signal handlers
# only set a flag, including during fork and registration; cleanup runs centrally.
exec perl - "$d/proof" "$d" <<'PERL'
use strict;
use warnings;
use POSIX qw(:sys_wait_h _exit);
use IO::Select;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use File::Path qw(remove_tree);

my ($proof, $dir) = @ARGV;
my %child;
my $shutdown = '';
$SIG{CHLD} = 'DEFAULT';
$SIG{$_} = sub { $shutdown ||= $_[0] } for qw(HUP INT TERM);
$SIG{PIPE} = 'IGNORE';
sub now { clock_gettime(CLOCK_MONOTONIC) }
sub interrupted { die "interrupted by $shutdown\n" if $shutdown }

sub spawn {
    my ($name, $mode) = @_;
    pipe(my $in_r, my $in_w) or die "pipe: $!\n";
    pipe(my $out_r, my $out_w) or die "pipe: $!\n";
    my $pid = fork();
    defined $pid or die "fork: $!\n";
    if ($pid == 0) {
        $SIG{$_} = 'DEFAULT' for qw(HUP INT TERM PIPE);
        close $in_w; close $out_r;
        for my $c (values %child) { close $c->{in}; close $c->{out} }
        open(STDIN, '<&', $in_r) or _exit(126);
        open(STDOUT, '>&', $out_w) or _exit(126);
        close $in_r; close $out_w;
        exec($proof, $mode, "$dir/proof.db") or _exit(127);
    }
    # No handler reaps or signals; even a signal during fork cannot lose pid.
    $child{$name} = { pid => $pid, in => $in_w, out => $out_r };
    close $in_r; close $out_w;
    interrupted();
}

sub reap {
    my ($c) = @_;
    return 1 unless defined $c->{pid};
    my $r;
    do { $r = waitpid($c->{pid}, WNOHANG) } while $r < 0 && $!{EINTR};
    return 0 if $r == 0;
    die "waitpid: $!\n" if $r < 0;
    $c->{status} = ${^CHILD_ERROR_NATIVE};
    $c->{pid} = undef;
    return 1;
}

sub send_go {
    my ($c) = @_;
    interrupted();
    defined $c->{pid} && !reap($c) or die "worker exited before release\n";
    my $n = syswrite($c->{in}, "go\n");
    defined $n && $n == 3 or die "worker release failed: $!\n";
}

sub expect {
    my ($c, $want) = @_;
    my $end = now() + 15;
    my $select = IO::Select->new($c->{out});
    my $line = '';
    while (1) {
        interrupted();
        my $left = $end - now();
        die "timeout waiting for $want\n" if $left <= 0;
        my @ready = $select->can_read($left < 0.1 ? $left : 0.1);
        if (!@ready) {
            die "worker exited waiting for $want\n" if reap($c);
            next;
        }
        my $n = sysread($c->{out}, my $byte, 1);
        if (!defined $n) { next if $!{EINTR}; die "read: $!\n" }
        die "worker closed output waiting for $want\n" if $n == 0;
        last if $byte eq "\n";
        $line .= $byte;
        die "oversized worker output\n" if length($line) > 200;
    }
    $line eq $want or die "expected $want, got $line\n";
    print "PASS $line\n";
}

sub stop_owner {
    my ($c) = @_;
    interrupted();
    defined $c->{pid} && !reap($c) or die "owner exited before stop\n";
    kill('STOP', $c->{pid}) == 1 or die "cannot stop owner: $!\n";
    my $end = now() + 5;
    while (now() < $end) {
        interrupted();
        my $r = waitpid($c->{pid}, WNOHANG | WUNTRACED);
        next if $r < 0 && $!{EINTR};
        die "waitpid stop: $!\n" if $r < 0;
        if ($r > 0) {
            # Perl's normalized $? can be zero for a stopped child on macOS.
            my $status = ${^CHILD_ERROR_NATIVE};
            if (WIFSTOPPED($status)) { print "PASS owner-stopped\n"; return }
            $c->{status} = $status; $c->{pid} = undef;
            die "owner exited before stop (status $status)\n";
        }
        select undef, undef, undef, 0.01;
    }
    die "timeout waiting for owner stop\n";
}

sub join_success {
    my ($c) = @_;
    my $end = now() + 5;
    while (!reap($c)) {
        interrupted();
        die "timeout joining worker\n" if now() >= $end;
        select undef, undef, undef, 0.01;
    }
    $c->{status} == 0 or die "worker failed with status $c->{status}\n";
}

sub cleanup {
    my @live;
    for my $c (values %child) {
        next if reap($c);
        # The unreaped PID cannot have been reused. A stopped worker must
        # continue before TERM can take effect.
        kill 'CONT', $c->{pid};
        kill 'TERM', $c->{pid};
        push @live, $c;
    }
    my $end = now() + 2;
    while (@live && now() < $end) {
        @live = grep { !reap($_) } @live;
        select undef, undef, undef, 0.01 if @live;
    }
    kill 'KILL', $_->{pid} for @live;
    $end = now() + 2;
    while (@live && now() < $end) {
        @live = grep { !reap($_) } @live;
        select undef, undef, undef, 0.01 if @live;
    }
    die "could not reap killed worker within cleanup deadline\n" if @live;
}

my $ok = eval {
    spawn('a', 'owner');
    spawn('b', 'observer');
    my ($a, $b) = @child{qw(a b)};
    expect($a, 'owner-ready');
    expect($b, 'observer-ready');
    send_go($a);
    expect($a, 'claimed');
    stop_owner($a);
    send_go($b);
    expect($b, 'observer-expired');
    interrupted();
    defined $a->{pid} && !reap($a) or die "owner exited before continue\n";
    kill('CONT', $a->{pid}) == 1 or die "cannot continue owner: $!\n";
    send_go($a);
    expect($a, 'expired-same-fence:0');
    join_success($a);
    send_go($b);
    expect($b, 'reopened-current:1:8:current');
    join_success($b);
    interrupted();
    1;
};
my $error = $@;
my $clean = eval { cleanup(); 1 };
$error .= $@ unless $clean;
remove_tree($dir);
if (!$ok || !$clean) { print STDERR "FAIL $error"; exit 1 }
PERL
