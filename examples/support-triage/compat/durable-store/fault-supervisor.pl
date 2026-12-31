use strict;
use warnings;
use POSIX qw(:sys_wait_h _exit);
use IO::Select;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use File::Path qw(remove_tree);
use File::Temp qw(tempdir);
 
my ($scenario, $blood) = @ARGV;
(@ARGV == 2 && ($scenario eq 'pause' || $scenario eq 'loss' || $scenario eq 'inbox' || $scenario eq 'effect') && defined $blood && length $blood)
    || (@ARGV == 1 && ($scenario eq 'selftest-buffered' || $scenario eq 'selftest-eof'))
    or die "usage: fault-supervisor.pl pause|loss|inbox|effect BLOOD | selftest-buffered|selftest-eof\n";
my $dir = tempdir('bloodapi-fault-witness.XXXXXXXX', TMPDIR => 1, CLEANUP => 0);
my $proof = "$dir/proof";
my %children;
my $shutdown = '';
$SIG{CHLD} = 'DEFAULT';
$SIG{$_} = sub { $shutdown ||= $_[0] } for qw(HUP INT TERM);
$SIG{PIPE} = 'IGNORE';
sub now { clock_gettime(CLOCK_MONOTONIC) }
sub interrupted { die "interrupted by $shutdown\n" if $shutdown }
sub spawn {
    my ($name, @command) = @_;
    pipe(my $in_r, my $in_w) or die "pipe: $!\n";
    pipe(my $out_r, my $out_w) or die "pipe: $!\n";
    my $pid = fork();
    defined $pid or die "fork: $!\n";
    if ($pid == 0) {
        $SIG{$_} = 'DEFAULT' for qw(HUP INT TERM PIPE);
        close $in_w; close $out_r;
        for my $c (values %children) { close $c->{in}; close $c->{out} }
        open(STDIN, '<&', $in_r) or _exit(126);
        if ($name ne 'build') { open(STDOUT, '>&', $out_w) or _exit(126) }
        close $in_r; close $out_w;
        exec(@command) or _exit(127);
    }
    # Signal handlers only set a flag, including across fork and registration.
    $children{$name} = { pid => $pid, in => $in_w, out => $out_r };
    close $in_r; close $out_w;
    interrupted();
    return $children{$name};
}
sub reap {
    my ($c) = @_;
    return 1 unless defined $c->{pid};
    my $r;
    do { $r = waitpid($c->{pid}, WNOHANG) } while $r < 0 && $!{EINTR};
    return 0 if $r == 0;
    die "waitpid: $!\n" if $r < 0;
    $c->{status} = ${^CHILD_ERROR_NATIVE}; $c->{pid} = undef;
    return 1;
}
sub signal_owned {
    my ($c, $signal) = @_;
    interrupted();
    defined $c->{pid} && !reap($c) or die "worker exited before $signal\n";
    kill($signal, $c->{pid}) == 1 or die "cannot send $signal: $!\n";
}
sub send_go {
    my ($c) = @_;
    interrupted();
    defined $c->{pid} && !reap($c) or die "worker exited before release\n";
    my $n = syswrite($c->{in}, "go\n");
    defined $n && $n == 3 or die "worker release failed: $!\n";
}
sub read_line {
    my ($c) = @_;
    my $end = now() + 15;
    my $select = IO::Select->new($c->{out});
    my $line = '';
    while (1) {
        interrupted();
        my $left = $end - now();
        die "timeout waiting for worker output\n" if $left <= 0;
        my @ready = $select->can_read($left < 0.1 ? $left : 0.1);
        next unless @ready;
        my $n = sysread($c->{out}, my $byte, 1);
        if (!defined $n) { next if $!{EINTR}; die "read: $!\n" }
        die "worker closed output\n" if $n == 0;
        last if $byte eq "\n";
        $line .= $byte;
        die "oversized worker output\n" if length($line) > 200;
    }
    return $line;
}
sub expect_eof {
    my ($c) = @_;
    my $end = now() + 5;
    my $select = IO::Select->new($c->{out});
    while (1) {
        interrupted();
        my $left = $end - now();
        die "timeout waiting for worker EOF\n" if $left <= 0;
        next unless $select->can_read($left < 0.1 ? $left : 0.1);
        my $n = sysread($c->{out}, my $byte, 1);
        if (!defined $n) { next if $!{EINTR}; die "read EOF: $!\n" }
        die "unexpected output before EOF\n" if $n != 0;
        print "PASS no-ack-before-EOF\n";
        return;
    }
}
sub expect {
    my ($c, $want) = @_;
    my $got = read_line($c);
    $got eq $want or die "expected $want, got $got\n";
    print "PASS $got\n";
}
sub join_child {
    my ($c, $limit) = @_;
    my $end = now() + ($limit // 5);
    while (!reap($c)) {
        interrupted();
        die "timeout joining worker\n" if now() >= $end;
        select undef, undef, undef, 0.01;
    }
    return $c->{status};
}
sub join_ok {
    my ($c, $limit) = @_;
    my $s = join_child($c, $limit);
    $s == 0 or die "worker failed: $s\n";
}
sub kill_worker {
    my ($c, $label) = @_;
    signal_owned($c, 'KILL');
    my $s = join_child($c);
    WIFSIGNALED($s) && WTERMSIG($s) == 9 or die "worker was not SIGKILLed: $s\n";
    print "PASS $label:SIGKILL\n";
}
sub stop_worker {
    my ($c) = @_;
    signal_owned($c, 'STOP');
    my $end = now() + 5;
    while (now() < $end) {
        interrupted();
        my $r = waitpid($c->{pid}, WNOHANG | WUNTRACED);
        next if $r < 0 && $!{EINTR};
        die "waitpid stop: $!\n" if $r < 0;
        if ($r > 0) {
            my $s = ${^CHILD_ERROR_NATIVE};
            if (WIFSTOPPED($s)) { print "PASS transaction-owner-stopped\n"; return }
            $c->{status} = $s; $c->{pid} = undef;
            die "owner exited before stop: $s\n";
        }
        select undef, undef, undef, 0.01;
    }
    die "timeout waiting for stop\n";
}
sub invoke {
    my ($mode, $db, $expected) = @_;
    my $c = spawn('single', $proof, $mode, $db);
    expect($c, $expected);
    join_ok($c);
}
sub pause_scenario {
    my $db = "$dir/pause.db";
    my $a = spawn('owner', $proof, 'owner', $db);
    my $b = spawn('observer', $proof, 'observer', $db);
    expect($b, 'observer-ready');
    expect($a, 'guard-passed-txn-open');
    stop_worker($a);
    send_go($b);
    expect($b, 'expired-contender-busy');
    signal_owned($a, 'CONT');
    send_go($a);
    my $commit = read_line($a);
    $commit eq 'commit-ok' || $commit =~ /^commit-error:.+$/ or die "unexpected commit result: $commit\n";
    print "OBSERVED $commit\n";
    join_ok($a);
    send_go($b);
    my $state = read_line($b);
    ($commit eq 'commit-ok' && $state eq 'reopened-stale') ||
        ($commit ne 'commit-ok' && $state eq 'reopened-initial') or die "inconsistent commit/reopen: $commit / $state\n";
    print "OBSERVED $state\n";
    expect($b, 'rollback-control:unchanged');
    expect($b, 'current-owner-reopened:8:current');
    join_ok($b);
}
sub loss_scenario {
    my $pre = "$dir/pre.db";
    invoke('setup', $pre, 'setup');
    my $a = spawn('pre', $proof, 'pre', $pre);
    expect($a, 'uncommitted-writes');
    kill_worker($a, 'before-commit');
    invoke('empty', $pre, 'reopened-empty:0:0:0:0:0:0');
    invoke('retry', $pre, 'retry-created:run-1');
    invoke('accepted', $pre, 'reopened-accepted:1:1:1:1:1:1:run-1');
    my $post = "$dir/post.db";
    invoke('setup', $post, 'setup');
    my $b = spawn('post', $proof, 'post', $post);
    expect($b, 'committed-before-ack');
    kill_worker($b, 'after-commit-before-ack');
    invoke('accepted', $post, 'reopened-accepted:1:1:1:1:1:1:run-1');
    invoke('retry', $post, 'retry-replayed:run-1');
    invoke('accepted', $post, 'reopened-accepted:1:1:1:1:1:1:run-1');
}
sub inbox_scenario {
    my $race = "$dir/inbox-race.db";
    invoke('setup', $race, 'setup');
    my $a = spawn('race-a', $proof, 'race', $race);
    my $b = spawn('race-b', $proof, 'race', $race);
    expect($a, 'ready'); expect($b, 'ready');
    send_go($a); send_go($b);
    my $ra = read_line($a); my $rb = read_line($b);
    join_ok($a); join_ok($b);
    (($ra eq 'created' && ($rb eq 'duplicate' || $rb eq 'busy')) ||
     ($rb eq 'created' && ($ra eq 'duplicate' || $ra eq 'busy')))
        or die "unexpected race outcomes: $ra / $rb\n";
    print "PASS independent-race:$ra:$rb\n";
    invoke('retry', $race, 'duplicate');
    invoke('one', $race, 'state:1');
    for my $mode ('payload-conflict', 'delivery-conflict', 'event-conflict') {
        invoke($mode, $race, 'conflict');
        invoke('one', $race, 'state:1');
    }
    for my $mode ('tenant', 'endpoint', 'provider') { invoke($mode, $race, 'created') }
    invoke('four', $race, 'state:4');
    invoke('swap-control', $race, 'swapped');
    my $bad = spawn('swapped-check', $proof, 'four', $race);
    my $bad_status = join_child($bad);
    WIFEXITED($bad_status) && WEXITSTATUS($bad_status) == 1 or die "swapped scope was not rejected: $bad_status\n";
    expect_eof($bad);
    print "PASS swapped-scope-rejected\n";
    my $pre = "$dir/inbox-pre.db";
    invoke('setup', $pre, 'setup');
    my $before = spawn('inbox-pre', $proof, 'pre', $pre);
    expect($before, 'uncommitted');
    kill_worker($before, 'inbox-before-commit');
    invoke('empty', $pre, 'state:0');
    invoke('retry', $pre, 'created');
    invoke('one', $pre, 'state:1');
    my $post = "$dir/inbox-post.db";
    invoke('setup', $post, 'setup');
    my $after = spawn('inbox-post', $proof, 'post', $post);
    expect($after, 'committed-before-ack');
    kill_worker($after, 'inbox-after-commit-before-ack');
    expect_eof($after);
    invoke('one', $post, 'state:1');
    invoke('retry', $post, 'duplicate');
    invoke('one', $post, 'state:1');
}
sub effect_scenario {
    my $pending = 'effect-state:6:inbox1:work1:effect0';
    my $done = 'effect-state:7:inbox1:work0:effect1';
    my $denied = "$dir/effect-denied.db";
    invoke('effect-denied-setup', $denied, 'effect-denied-setup');
    invoke('effect-denied-state', $denied, 'effect-state:6:denied:inbox1:work1:effect0');
    invoke('effect-retry', $denied, 'rejected');
    invoke('effect-denied-state', $denied, 'effect-state:6:denied:inbox1:work1:effect0');
    my $pre = "$dir/effect-pre.db";
    invoke('effect-setup', $pre, 'effect-setup');
    for my $mode ('wrong-tenant', 'stale', 'injected') {
        invoke($mode, $pre, $mode eq 'injected' ? 'injected-rollback' : 'rejected');
        invoke('effect-pending', $pre, $pending);
    }
    my $before = spawn('effect-pre', $proof, 'effect-pre', $pre);
    expect($before, 'effect-uncommitted');
    kill_worker($before, 'effect-before-commit');
    expect_eof($before);
    invoke('effect-pending', $pre, $pending);
    invoke('effect-retry', $pre, 'effect-applied');
    invoke('effect-done', $pre, $done);
    invoke('effect-retry', $pre, 'no-work');
    invoke('effect-duplicate', $pre, 'duplicate');
    invoke('effect-done', $pre, $done);

    my $post = "$dir/effect-post.db";
    invoke('effect-setup', $post, 'effect-setup');
    my $after = spawn('effect-post', $proof, 'effect-post', $post);
    expect($after, 'effect-committed-before-ack');
    kill_worker($after, 'effect-after-commit-before-ack');
    expect_eof($after);
    invoke('effect-done', $post, $done);
    invoke('effect-retry', $post, 'no-work');
    invoke('effect-duplicate', $post, 'duplicate');
    invoke('effect-done', $post, $done);

    my $race = "$dir/effect-race.db";
    invoke('effect-setup', $race, 'effect-setup');
    my $a = spawn('effect-race-a', $proof, 'effect-race', $race);
    expect($a, 'ready');
    my $b = spawn('effect-race-b', $proof, 'effect-race', $race);
    expect($b, 'ready');
    send_go($a); send_go($b);
    my $ra = read_line($a); my $rb = read_line($b);
    join_ok($a); join_ok($b);
    (($ra eq 'effect-applied' && ($rb eq 'no-work' || $rb eq 'busy')) ||
     ($rb eq 'effect-applied' && ($ra eq 'no-work' || $ra eq 'busy')))
        or die "unexpected effect race outcomes: $ra / $rb\n";
    print "PASS effect-race:$ra:$rb\n";
    invoke('effect-done', $race, $done);
    invoke('effect-retry', $race, 'no-work');
    invoke('effect-duplicate', $race, 'duplicate');
    invoke('effect-done', $race, $done);
}
sub cleanup {
    my @live;
    for my $c (values %children) {
        next if reap($c);
        kill 'CONT', $c->{pid}; kill 'TERM', $c->{pid}; push @live, $c;
    }
    my $end = now() + 2;
    while (@live && now() < $end) { @live = grep { !reap($_) } @live; select undef, undef, undef, 0.01 if @live }
    kill 'KILL', $_->{pid} for @live;
    $end = now() + 2;
    while (@live && now() < $end) { @live = grep { !reap($_) } @live; select undef, undef, undef, 0.01 if @live }
    die "could not reap killed worker within cleanup deadline\n" if @live;
}
my $ok = eval {
    if ($scenario eq 'selftest-buffered') {
        my $c = spawn('buffered', $^X, '-e', 'print "buffered-after-exit\\n"');
        join_ok($c);
        expect($c, 'buffered-after-exit');
    } elsif ($scenario eq 'selftest-eof') {
        my $c = spawn('extra-output', $^X, '-e', 'print "unexpected-ack\\n"');
        join_ok($c);
        my $accepted = eval { expect_eof($c); 1 };
        !$accepted && $@ =~ /unexpected output before EOF/ or die "EOF control did not reject output\n";
        print "PASS EOF-control-rejected-output\n";
    } else {
        my $target = $scenario eq 'pause' ? 'durable_transaction_pause.main' :
                     ($scenario eq 'inbox' || $scenario eq 'effect') ? 'durable_inbox_witness.main' : 'durable_process_loss.main';
        my $build = spawn('build', $blood, 'build', '--frozen', $target, '-o', $proof);
        # Compiler output is inherited; its actual exit status is bounded.
        join_ok($build, 120);
        if ($scenario eq 'pause') { pause_scenario() }
        elsif ($scenario eq 'inbox') { inbox_scenario() }
        elsif ($scenario eq 'effect') { effect_scenario() }
        else { loss_scenario() }
    }
    interrupted();
    1;
};
my $error = $@;
my $clean = eval { cleanup(); 1 };
$error .= $@ unless $clean;
if ($clean) {
    my $errors;
    remove_tree($dir, { error => \$errors });
    if (@$errors) { $error .= "could not remove private scratch directory $dir\n"; $clean = 0 }
} else {
    $error .= "private scratch retained at $dir\n";
}
if (!$ok || !$clean) { print STDERR "FAIL $error"; exit 1 }
