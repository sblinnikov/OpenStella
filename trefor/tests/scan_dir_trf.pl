#!/usr/bin/env perl

use strict;
use warnings;
use File::Basename qw(basename dirname);
use File::Find;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Cwd qw(abs_path getcwd);
use Errno qw(EINTR);
use IO::Select;
use IPC::Open3 qw(open3);
use POSIX qw(WNOHANG);
use Symbol qw(gensym);
use Time::HiRes qw(sleep time);

my $script_dir = abs_path(dirname(__FILE__))
    or die "Unable to resolve script directory: $!";
my $trefor_dir = abs_path(File::Spec->catdir($script_dir, '..'))
    or die "Unable to resolve Trefor directory: $!";
my $binary = shift @ARGV ||
    File::Spec->catfile($trefor_dir, 'build-asan', 'trefor');
my $search_root = shift @ARGV ||
    File::Spec->catdir($trefor_dir, '..');

die "Usage: scan_dir_trf.pl [asan-trefor-binary [search-root]]\n"
    if @ARGV;

$binary = abs_path($binary)
    or die "Unable to resolve trefor executable: $binary";
$search_root = abs_path($search_root)
    or die "Unable to resolve search root: $search_root";

die "Trefor binary is not executable: $binary\n" if !-x $binary;
die "Search root is not a directory: $search_root\n" if !-d $search_root;

my $timeout_seconds = 12;
my $leak_detection_supported = $^O ne 'darwin';
my $asan_options = 'detect_leaks=' . ($leak_detection_supported ? '1' : '0') .
    ':halt_on_error=0:print_stacktrace=1';
my $ubsan_options = 'print_stacktrace=1:halt_on_error=0';
my $leak_detection_note = $leak_detection_supported ? '' :
    'Leak detection disabled: this Darwin AddressSanitizer runtime does not support detect_leaks=1.';
my $report_dir = File::Spec->catdir($trefor_dir, 'build-asan');
my $report_path = File::Spec->catfile(
    $report_dir, 'trefor_dir_sanitizer_report.txt');

my (@inputs, @include_dirs);
my %include_dir_seen;
find(
    {
        no_chdir => 1,
        wanted => sub {
            my $path = $File::Find::name;
            if (-d $path) {
                my $name = basename($path);
                if ($path eq $trefor_dir ||
                    $name eq '.git' ||
                    $name eq 'CMakeFiles' ||
                    $name =~ /^build/) {
                    $File::Find::prune = 1;
                }
                return;
            }
            if (-f $path) {
                push @inputs, $path if $path =~ /\.trf\z/i;
                if ($path =~ /\.inc\z/i) {
                    my $include_dir = dirname($path);
                    push @include_dirs, $include_dir
                        if !$include_dir_seen{$include_dir}++;
                }
            }
        },
    },
    $search_root
);
@inputs = sort @inputs;
@include_dirs = sort @include_dirs;

die "No .trf files found under $search_root\n" if !@inputs;

sub shell_quote {
    my ($argument) = @_;
    $argument =~ s/'/'\\''/g;
    return "'$argument'";
}

sub write_include_path_config {
    my ($directory, $paths) = @_;
    my $config_path = File::Spec->catfile($directory, '.trfrc');
    open my $config, '>:raw', $config_path
        or die "Unable to write include path configuration $config_path: $!";
    print {$config} "# PATH\n";
    for my $search_path (@$paths) {
        my $path = $search_path;
        $path .= '/' if $path !~ m{[\\/]\z};
        # fopenUsingPath drops the first character from each configured path.
        $path =~ s{^/}{//};
        print {$config} "$path\n";
    }
    print {$config} "# ENDPATH\n";
    close $config
        or die "Unable to close include path configuration $config_path: $!";
}

sub capture_process {
    my ($command, $working_directory, $timeout) = @_;
    my ($writer, $reader);
    my $error_reader = gensym();
    my $pid;

    {
        my $original_directory = getcwd();
        my $opened = eval {
            chdir $working_directory
                or die "Unable to enter $working_directory: $!";
            $pid = open3($writer, $reader, $error_reader, @$command);
            1;
        };
        my $open_error = $@;
        chdir $original_directory
            or die "Unable to restore working directory: $!";
        die $open_error if !$opened;
    }
    close $writer;

    my $selector = IO::Select->new($reader, $error_reader);
    my ($stdout, $stderr) = ('', '');
    my %streams = (
        fileno($reader) => \$stdout,
        fileno($error_reader) => \$stderr,
    );
    my $deadline = time() + $timeout;
    my ($status, $timed_out);
    $timed_out = 0;

    while (1) {
        if (!defined $status) {
            my $waited = waitpid($pid, WNOHANG);
            if ($waited == $pid) {
                $status = $?;
            } elsif ($waited == -1) {
                die "Unable to wait for process $pid: $!";
            }
        }

        last if defined $status && !$selector->count();

        if (!defined $status && time() >= $deadline) {
            $timed_out = 1;
            kill 'TERM', $pid;
            sleep(0.1);
            kill 'KILL', $pid;
            waitpid($pid, 0);
            $status = $?;
        }

        my $wait = defined $status ? 0.1 : $deadline - time();
        $wait = 0.1 if $wait > 0.1;
        $wait = 0 if $wait < 0;
        my @ready = $selector->can_read($wait);
        for my $handle (@ready) {
            my $fd = fileno($handle);
            my $count = sysread($handle, my $buffer, 8192);
            if (!defined $count) {
                next if $! == EINTR;
                die "Unable to read process output: $!";
            }
            if ($count == 0) {
                $selector->remove($handle);
                close $handle;
                delete $streams{$fd};
                next;
            }
            ${$streams{$fd}} .= $buffer;
        }
    }

    return ($status, $timed_out, $stdout, $stderr);
}

sub source_locations {
    my ($text) = @_;
    my @locations;
    while ($text =~ /([A-Za-z0-9_\.\/\\-]+\.(?:c|h|cc|cpp|cxx|f|f90|f95):\d+(?::\d+)?)/g) {
        push @locations, $1;
    }
    my %seen;
    return grep { !$seen{$_}++ } @locations;
}

sub diagnostic_findings {
    my ($text) = @_;
    my @matches;
    my $marker = qr{
        ERROR:\s*(AddressSanitizer|UndefinedBehaviorSanitizer|LeakSanitizer):\s*([^\r\n]+)
        |runtime\serror:\s*([^:\r\n]+)
        |AddressSanitizer:\s*([A-Z_]+)
        |UndefinedBehaviorSanitizer:\s*([^\r\n]+)
        |LeakSanitizer:\s*([^\r\n]+)
        |ERROR:\s*([^\r\n]+)
    }ix;

    while ($text =~ /$marker/g) {
        my $start = $-[0];
        my $line_start = rindex($text, "\n", $start);
        $line_start = 0 if $line_start < 0;
        $line_start++ if $line_start > 0;

        my $type;
        if (defined $1) {
            my ($tool, $description) = ($1, $2);
            $description =~ s/\s+on address\b.*//i;
            $description =~ s/\s+on thread\b.*//i;
            $description =~ s/\s+\(.*\)\s*$//;
            $type = "$tool: $description";
        } elsif (defined $3) {
            $type = 'UBSan: ' . $3;
        } elsif (defined $4) {
            $type = "AddressSanitizer: $4";
        } elsif (defined $5) {
            $type = "UndefinedBehaviorSanitizer: $5";
        } elsif (defined $6) {
            $type = "LeakSanitizer: $6";
        } else {
            $type = 'ERROR: ' . $7;
        }
        push @matches, [$line_start, $type];
    }

    if (!@matches && $text =~ /SUMMARY:\s*([^\r\n]+)/) {
        push @matches, [$-[0], "SUMMARY: $1"];
    }

    my @findings;
    for my $index (0 .. $#matches) {
        my ($start, $type) = @{$matches[$index]};
        my $end = $index < $#matches ? $matches[$index + 1][0] : length($text);
        my $section = substr($text, $start, $end - $start);
        push @findings, {
            type => $type,
            locations => [source_locations($section)],
        };
    }
    return @findings;
}

sub read_signal {
    my ($status) = @_;
    my $signal = $status & 127;
    return if !$signal;
    my %names = (
        1 => 'SIGHUP',
        2 => 'SIGINT',
        3 => 'SIGQUIT',
        4 => 'SIGILL',
        6 => 'SIGABRT',
        8 => 'SIGFPE',
        9 => 'SIGKILL',
        10 => 'SIGBUS',
        11 => 'SIGSEGV',
        13 => 'SIGPIPE',
        15 => 'SIGTERM',
    );
    return $names{$signal} || "signal $signal";
}

sub exit_reason {
    my ($stdout, $stderr) = @_;
    my @lines = grep { /\S/ } split /[\r\n]+/, "$stderr\n$stdout";
    my ($reason) = grep {
        /include|not found|cannot|error|failed/i
    } @lines;
    $reason = $lines[0] if !defined $reason && @lines;
    return 'no diagnostic output (possibly missing input/include)' if !defined $reason;
    $reason =~ s/\s+/ /g;
    return length($reason) > 300 ? substr($reason, 0, 297) . '...' : $reason;
}

local $ENV{ASAN_OPTIONS} = $asan_options;
local $ENV{UBSAN_OPTIONS} = $ubsan_options;

my (@problems, %groups);
my (@nonzero_exit_details, %exit_code_counts);
my ($checked, $zero_exits, $nonzero_exits) = (0, 0, 0);

for my $input (@inputs) {
    my $source_dir = dirname($input);
    my $input_name = basename($input);
    my $temporary_dir = tempdir(CLEANUP => 1);
    write_include_path_config($temporary_dir, \@include_dirs);
    my @command = ($binary, $input_name, $temporary_dir, '0');
    my $display_command = join ' ', map { shell_quote($_) } @command;
    my ($status, $timed_out, $stdout, $stderr) = do {
        local $ENV{HOME} = $temporary_dir;
        capture_process(\@command, $source_dir, $timeout_seconds);
    };
    my $signal = read_signal($status);
    my $exit_code;
    if (!$signal && !$timed_out) {
        $exit_code = $status >> 8;
        if ($exit_code == 0) {
            $zero_exits++;
        } else {
            $nonzero_exits++;
            $exit_code_counts{$exit_code}++;
            push @nonzero_exit_details, {
                input => File::Spec->abs2rel($input, $search_root),
                code => $exit_code,
                reason => exit_reason($stdout, $stderr),
            };
        }
    }
    my $combined_output = "$stdout\n$stderr";
    my $has_marker = $combined_output =~
        /AddressSanitizer|UndefinedBehaviorSanitizer|LeakSanitizer|runtime error:|ERROR:|SUMMARY:/i;
    my $problem = $timed_out || $signal || $has_marker;
    $checked++;
    next if !$problem;

    my @reasons;
    push @reasons, 'timeout' if $timed_out;
    push @reasons, "terminated by $signal" if $signal;
    push @reasons, 'sanitizer/error marker in output' if $has_marker;
    my @findings = diagnostic_findings($combined_output);
    push @findings, {
        type => "Process termination: $signal",
        locations => [],
    } if $signal;
    push @findings, {
        type => 'Timeout',
        locations => [],
    } if $timed_out;
    if (!@findings && $has_marker) {
        push @findings, {
            type => 'Sanitizer or error marker (details not parsed)',
            locations => [source_locations($combined_output)],
        };
    }

    my $relative_input = File::Spec->abs2rel($input, $search_root);
    push @problems, {
        input => $input,
        relative_input => $relative_input,
        command => $display_command,
        working_directory => $source_dir,
        status => $status,
        signal => $signal,
        timed_out => $timed_out,
        reasons => \@reasons,
        stdout => $stdout,
        stderr => $stderr,
        findings => \@findings,
    };

    for my $finding (@findings) {
        my @locations = @{$finding->{locations}};
        my $key = $finding->{type} . "\n" . join(' -> ', @locations);
        $groups{$key} ||= {
            type => $finding->{type},
            locations => \@locations,
            examples => [],
            files => {},
        };
        if (!$groups{$key}{files}{$relative_input}++) {
            push @{$groups{$key}{examples}}, $relative_input;
        }
    }
}

make_path($report_dir) if !-d $report_dir;
open my $report, '>:raw', $report_path
    or die "Unable to write report $report_path: $!";

print {$report} "Directory with .trf sanitizer scan\n";
print {$report} "Search root: $search_root\n";
print {$report} "Sanitized binary: $binary\n";
print {$report} "ASAN_OPTIONS=$asan_options\n";
print {$report} "UBSAN_OPTIONS=$ubsan_options\n";
print {$report} "$leak_detection_note\n" if $leak_detection_note;
print {$report} "Per-file timeout: ${timeout_seconds}s\n";
print {$report} "Include search directories: " .
    (@include_dirs ? join(', ', @include_dirs) : '(none found)') . "\n";
print {$report} "Files found: " . scalar(@inputs) . "\n";
print {$report} "Files checked: $checked\n";
print {$report} "Problem files: " . scalar(@problems) . "\n";
print {$report} "Normal files: " . ($checked - scalar(@problems)) . "\n";
print {$report} "Exit code 0 (full-generation successes): $zero_exits\n";
print {$report} "Nonzero exit codes: $nonzero_exits\n";
if (%exit_code_counts) {
    print {$report} "Exit code breakdown:\n";
    for my $code (sort { $a <=> $b } keys %exit_code_counts) {
        print {$report} "  $code: $exit_code_counts{$code}\n";
    }
}
print {$report} "\n=== Nonzero exit details ===\n";
if (!@nonzero_exit_details) {
    print {$report} "No nonzero exits.\n";
}
for my $detail (@nonzero_exit_details) {
    print {$report} "$detail->{input}: exit $detail->{code}; $detail->{reason}\n";
}
print {$report} "\n";

print {$report} "=== Full logs for problem files ===\n";
if (!@problems) {
    print {$report} "No sanitizer diagnostics, crashes, or timeouts detected.\n";
}
for my $problem (@problems) {
    print {$report} "\n--- $problem->{relative_input} ---\n";
    print {$report} "Path: $problem->{input}\n";
    print {$report} "Working directory: $problem->{working_directory}\n";
    print {$report} "Command: $problem->{command}\n";
    print {$report} "Reason: " . join(', ', @{$problem->{reasons}}) . "\n";
    print {$report} "Wait status: $problem->{status}\n";
    print {$report} "Signal: $problem->{signal}\n" if $problem->{signal};
    print {$report} "Timed out: yes\n" if $problem->{timed_out};
    print {$report} "\n[stdout]\n";
    print {$report} length($problem->{stdout}) ? $problem->{stdout} : "(empty)\n";
    print {$report} "\n[stderr]\n";
    print {$report} length($problem->{stderr}) ? $problem->{stderr} : "(empty)\n";
    print {$report} "\n";
}

print {$report} "\n=== Unique findings grouped by type and source stack ===\n";
if (!keys %groups) {
    print {$report} "No findings to group.\n";
}
for my $key (sort keys %groups) {
    my $group = $groups{$key};
    print {$report} "\nType: $group->{type}\n";
    print {$report} "Source locations: " .
        (@{$group->{locations}} ? join(' -> ', @{$group->{locations}}) : '(none captured)') .
        "\n";
    print {$report} "Affected files: " . scalar(@{$group->{examples}}) . "\n";
    print {$report} "Examples: " . join(', ', @{$group->{examples}}) . "\n";
}
close $report or die "Unable to close report $report_path: $!";

print "Directory with .trf sanitizer scan complete\n";
print "Files found: " . scalar(@inputs) . "\n";
print "Files checked: $checked\n";
print "Normal files: " . ($checked - scalar(@problems)) . "\n";
print "Exit code 0 (full-generation successes): $zero_exits\n";
print "Nonzero exit codes: $nonzero_exits\n";
print "Problem files: " . scalar(@problems) . "\n";
print "Unique findings: " . scalar(keys %groups) . "\n";
print "Report: $report_path\n";
if (keys %groups) {
    print "\nUnique sanitizer/error findings:\n";
    for my $key (sort keys %groups) {
        my $group = $groups{$key};
        print "- $group->{type}\n";
        print "  source: " .
            (@{$group->{locations}} ? join(' -> ', @{$group->{locations}}) : '(none captured)') .
            "\n";
        print "  examples: " . join(', ', @{$group->{examples}}) . "\n";
    }
}
