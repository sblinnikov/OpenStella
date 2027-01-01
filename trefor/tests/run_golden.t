#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Basename qw(basename dirname);
use File::Spec;
use Cwd qw(getcwd);
use Errno qw(EINTR);
use IO::Select;
use IPC::Open3 qw(open3);
use Symbol qw(gensym);

my $script_dir = File::Spec->rel2abs(dirname(__FILE__));
my $binary = shift @ARGV || $ENV{TREFOR_BIN};
my $golden_dir = shift @ARGV || $ENV{TREFOR_GOLDEN_DIR} ||
    File::Spec->catdir($script_dir, 'golden');
my $use_valgrind = ($ENV{ENABLE_VALGRIND} || '') =~ /^(?:1|ON|TRUE)$/i;
my $valgrind = $ENV{TREFOR_VALGRIND_EXECUTABLE} || '';

if (@ARGV) {
    BAIL_OUT('Usage: run_golden.t [trefor-binary [golden-directory]]');
}
if (!$binary) {
    BAIL_OUT('Pass the trefor binary or set TREFOR_BIN');
}
if ($use_valgrind && !$valgrind) {
    BAIL_OUT('ENABLE_VALGRIND is set but TREFOR_VALGRIND_EXECUTABLE is missing');
}

$binary = File::Spec->rel2abs($binary);
$golden_dir = File::Spec->rel2abs($golden_dir);
$valgrind = File::Spec->rel2abs($valgrind) if $use_valgrind;

if (!-x $binary) {
    BAIL_OUT("Trefor executable is missing or not executable: $binary");
}
if ($use_valgrind && !-x $valgrind) {
    BAIL_OUT("Valgrind executable is missing or not executable: $valgrind");
}
if (!-d $golden_dir) {
    BAIL_OUT("Golden fixture directory does not exist: $golden_dir");
}

sub capture_command {
    my (@command) = @_;
    my ($writer, $reader);
    my $error_reader = gensym();
    my $pid = open3($writer, $reader, $error_reader, @command);
    close $writer;

    my $selector = IO::Select->new($reader, $error_reader);
    my ($stdout, $stderr) = ('', '');
    my %stream = (
        fileno($reader) => \$stdout,
        fileno($error_reader) => \$stderr,
    );

    while (my @ready = $selector->can_read()) {
        for my $handle (@ready) {
            my $fd = fileno($handle);
            my $count = sysread($handle, my $buffer, 8192);
            if (!defined $count) {
                next if $! == EINTR;
                die "Unable to read child process output: $!";
            }
            if ($count == 0) {
                $selector->remove($handle);
                close $handle;
                delete $stream{$fd};
                next;
            }
            ${$stream{$fd}} .= $buffer;
        }
    }

    waitpid($pid, 0) == $pid or die "Unable to wait for child process: $!";
    return ($?, $stdout, $stderr);
}

sub read_file {
    my ($path) = @_;
    open my $handle, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $contents = <$handle>;
    close $handle or die "Unable to close $path: $!";
    return defined $contents ? $contents : '';
}

sub write_file {
    my ($path, $contents) = @_;
    open my $handle, '>:raw', $path or die "Unable to write $path: $!";
    print {$handle} $contents or die "Unable to write $path: $!";
    close $handle or die "Unable to close $path: $!";
}

my @inputs = sort glob(File::Spec->catfile($golden_dir, '*.trf'));
if (!@inputs) {
    BAIL_OUT("No .trf golden inputs found in $golden_dir");
}

for my $input (@inputs) {
    my $name = basename($input, '.trf');
    my $expected = File::Spec->catfile($golden_dir, "$name.expected.f");
    my $temporary_dir = tempdir(CLEANUP => 1);
    my $actual = File::Spec->catfile($temporary_dir, "$name.f");

    if (!-f $expected) {
        fail("$name: expected output exists");
        next;
    }

    my ($status, $stdout, $stderr);
    my $original_dir = getcwd();
    my $run_ok = eval {
        chdir $golden_dir or die "Unable to enter $golden_dir: $!";
        my @command = $use_valgrind
            ? ($valgrind, '--leak-check=full', '--show-leak-kinds=all',
                '--track-origins=yes', '--error-exitcode=1')
            : ();
        push @command, $binary, basename($input), $temporary_dir, '0';
        ($status, $stdout, $stderr) = capture_command(@command);
        1;
    };
    my $run_error = $@;
    chdir $original_dir or die "Unable to restore working directory: $!";

    if (!$run_ok) {
        fail("$name: trefor runs");
        diag($run_error);
        next;
    }

    is($status, 0, "$name: trefor exits successfully");
    if ($status != 0) {
        diag("stdout:\n$stdout\nstderr:\n$stderr");
    }

    my $has_sanitizer_diagnostic =
        $stderr =~ /AddressSanitizer|UndefinedBehaviorSanitizer|LeakSanitizer|runtime error:/i;
    my $has_valgrind_diagnostic = $use_valgrind && (
        $stderr =~ /ERROR SUMMARY:\s*[1-9]\d*\s+errors?/i ||
        $stderr =~ /definitely lost:\s*[1-9][\d,]*\s+bytes?/i ||
        $stderr =~ /Invalid read|Invalid write|Conditional jump or move depends on uninitialised value/i
    );
    ok(!$has_sanitizer_diagnostic && !$has_valgrind_diagnostic,
        "$name: stderr has no sanitizer or Valgrind diagnostics")
        or diag("Memory diagnostic in stderr:\n$stderr");

    if (!-f $actual) {
        fail("$name: generated output exists");
        diag("trefor did not create $actual\nstdout:\n$stdout\nstderr:\n$stderr");
        next;
    }

    my $expected_content = read_file($expected);
    my $actual_content = read_file($actual);
    $expected_content =~ s/\r\n/\n/g;
    $actual_content =~ s/\r\n/\n/g;

    if ($actual_content eq $expected_content) {
        pass("$name: output matches expected");
        next;
    }

    my $normalized_expected =
        File::Spec->catfile($temporary_dir, 'expected.normalized');
    my $normalized_actual =
        File::Spec->catfile($temporary_dir, 'actual.normalized');
    write_file($normalized_expected, $expected_content);
    write_file($normalized_actual, $actual_content);

    my $diff = eval {
        my ($diff_status, $diff_stdout, $diff_stderr) =
            capture_command('diff', '-u', $normalized_expected, $normalized_actual);
        $diff_stdout . $diff_stderr;
    };
    my $diff_error = $@;

    diag("Output mismatch for $name:\n" .
        ($diff_error ? $diff_error : $diff));
    fail("$name: output matches expected");
}

done_testing();
