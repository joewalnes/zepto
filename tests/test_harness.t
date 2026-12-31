#!/usr/bin/env perl
# Exercise runner.pl with disposable scripts. No terminal server is needed.
use strict;
use warnings;
use Test::More;
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);

my $dir = tempdir(CLEANUP => 1);
make_path("$dir/scripts/tier1");
copy('qa/runner.pl', "$dir/runner.pl") or die $!;

sub fixture {
    my ($name, $source) = @_;
    open my $fh, '>', "$dir/$name" or die $!;
    print $fh "#!/bin/sh\n$source\n";
    close $fh or die $!;
    chmod 0755, "$dir/$name" or die $!;
}

fixture('hangon', 'exit 0');  # never query or stop real sessions
local $ENV{PATH} = "$dir:$ENV{PATH}";
fixture('scripts/tier1/good.sh', q{echo '  PASS example'});
fixture('scripts/tier1/bad.sh', q{printf '  FAIL example \342\230\203\n'});
fixture('scripts/tier1/skipped.sh', q{echo '  SKIP unavailable'});
fixture('scripts/tier1/empty.sh', q{echo 'nothing happened'});
fixture('scripts/tier1/aborted.sh', q{echo '  PASS first'; kill -TERM $$});
fixture('scripts/tier1/error.sh', q{exit 7});

sub run_case {
    my ($success, $pattern, @args) = @_;
    my $label = join(' ', @args);
    open my $pipe, '-|', $^X, "$dir/runner.pl", @args or die $!;
    my $out = do { local $/; <$pipe> };
    close $pipe;
    my $status = $?;
    utf8::decode($out);
    is($status == 0 ? 1 : 0, $success, "$label exit status");
    like($out, $pattern, "$label reports the reason");
}

run_case(1, qr/6 scripts/, '--list');
run_case(1, qr/1 passed/, '--filter', 'good');
run_case(1, qr/1 skipped/, '--filter', 'skipped');
run_case(0, qr/FAIL example \x{2603}.*1 failed/s, '--filter', 'bad');
run_case(0, qr/exited with code 7/, '--filter', 'error');
run_case(0, qr/No test scripts/, '--filter', 'missing');
run_case(0, qr/--jobs/, '--jobs', 0);
run_case(0, qr/no assertions/i, '--filter', 'empty');
run_case(0, qr/signal 15/, '--filter', 'aborted');
run_case(0, qr/signal 15/, '--serial', '--filter', 'aborted');

done_testing();
