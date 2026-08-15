#!/usr/bin/env perl

# Test runner for pdfpreview.pl. Uses only core modules plus Test::More.
# Skips entirely if pdftoppm isn't on PATH, since rendering is the one
# thing this script cannot do without an external tool.

use strict;
use warnings;
use File::Temp qw(tempdir);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Find qw(find);
use File::Basename qw(dirname);
use Cwd qw(abs_path getcwd);
use Test::More;

my $root   = abs_path(dirname(__FILE__) . '/..');
my $script = "$root/pdfpreview.pl";

if (!grep { -x "$_/pdftoppm" } split /:/, ($ENV{PATH} // '')) {
    plan skip_all => 'pdftoppm not found on PATH';
}

# --- Happy path: fixture-based, first run produces the documented output. ---
{
    my $dir = tempdir(CLEANUP => 1);
    copy_tree("$root/t/fixtures/demo", $dir);
    copy("$dir/README.before.md", "$dir/README.md") or die $!;

    my $out = run_in($dir, "perl '$script' --file README.md");
    like($out, qr/wrote README\.md/, 'first run reports it wrote the file');
    like($out, qr/wrote 3 preview PNG/, 'first run reports it wrote 3 previews');

    my $got      = slurp("$dir/README.md");
    my $expected = slurp("$root/t/fixtures/demo/README.after.md");
    is($got, $expected, 'first-run output matches the documented fixture');

    for my $png (qw(assets/preview/report.png assets/papers/preview/a.png assets/papers/sub/preview/b.png)) {
        ok(-f "$dir/$png", "preview generated at the conventional path: $png");
    }

    # --- Idempotency: a second run makes no further changes. ---
    my %before = map { $_ => slurp_bytes("$dir/$_") }
        qw(assets/preview/report.png assets/papers/preview/a.png assets/papers/sub/preview/b.png);

    my $out2 = run_in($dir, "perl '$script' --file README.md");
    like($out2, qr/already up to date/, 'second run is a no-op');
    is(slurp("$dir/README.md"), $expected, 'README content unchanged after second run');

    for my $png (sort keys %before) {
        is(slurp_bytes("$dir/$png"), $before{$png}, "preview bytes unchanged after second run: $png");
    }

    # --- --check mode agrees. ---
    my ($check_out, $check_status) = run_with_status($dir, "perl '$script' --file README.md --check");
    is($check_status, 0, '--check exits 0 when up to date');
}

# --- --check mode on a stale README exits non-zero without writing. ---
{
    my $dir = tempdir(CLEANUP => 1);
    copy_tree("$root/t/fixtures/demo", $dir);
    copy("$dir/README.before.md", "$dir/README.md") or die $!;

    my (undef, $status) = run_with_status($dir, "perl '$script' --file README.md --check");
    isnt($status, 0, '--check exits non-zero on a stale (unrendered) file');
    ok(!-f "$dir/assets/preview/report.png", '--check does not write preview files');
}

# --- Error cases: each must fail loudly with a specific message. ---
{
    my %error_cases = (
        'malformed marker (missing colon)' => [
            qq{<!--[[ pdf assets/x.pdf ]]-->\n<!--/-->\n},
            [],
            qr/unrecognized marker/,
        ],
        'pdf: path that does not exist' => [
            qq{<!--[[ pdf: nope.pdf ]]-->\n<!--/-->\n},
            [],
            qr/file not found: 'nope\.pdf'/,
        ],
        'pdf: path that is not a .pdf' => [
            qq{<!--[[ pdf: README.md ]]-->\n<!--/-->\n},
            [],
            qr/does not look like a PDF file/,
        ],
        'pdf-gallery: directory that does not exist' => [
            qq{<!--[[ pdf-gallery: ghost ]]-->\n<!--/-->\n},
            [],
            qr/directory not found: 'ghost'/,
        ],
        'pdf-gallery: directory with no PDFs' => [
            qq{<!--[[ pdf-gallery: empty ]]-->\n<!--/-->\n},
            ['empty'],
            qr/no PDF files found under 'empty'/,
        ],
    );

    for my $name (sort keys %error_cases) {
        my ($content, $mkdirs, $expect) = @{ $error_cases{$name} };
        my $dir = tempdir(CLEANUP => 1);
        make_path("$dir/$_") for @$mkdirs;
        write_to("$dir/README.md", $content);
        my ($out, $status) = run_with_status($dir, "perl '$script' --file README.md 2>&1");
        isnt($status, 0, "exits non-zero: $name");
        like($out, $expect, "error message: $name");
    }
}

# --- --no-badge / empty --border-color still render successfully. ---
{
    my $dir = tempdir(CLEANUP => 1);
    copy_tree("$root/t/fixtures/demo", $dir);
    copy("$dir/README.before.md", "$dir/README.md") or die $!;
    my ($out, $status) = run_with_status($dir, "perl '$script' --file README.md --no-badge --border-color ''");
    is($status, 0, 'runs cleanly with badge and border disabled');
    ok(-f "$dir/assets/preview/report.png", 'preview still generated with decoration disabled');
}

done_testing();

# --- helpers ---

sub run_in {
    my ($dir, $cmd) = @_;
    my $cwd = getcwd();
    chdir $dir or die $!;
    my $out = `$cmd`;
    chdir $cwd;
    return $out;
}

sub run_with_status {
    my ($dir, $cmd) = @_;
    my $cwd = getcwd();
    chdir $dir or die $!;
    my $out    = `$cmd`;
    my $status = $? >> 8;
    chdir $cwd;
    return ($out, $status);
}

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

sub slurp_bytes {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    return <$fh>;
}

sub write_to {
    my ($path, $content) = @_;
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} $content;
    close $fh;
    return;
}

sub copy_tree {
    my ($src, $dst) = @_;
    find({
        wanted => sub {
            return unless -f;
            (my $rel = $File::Find::name) =~ s/^\Q$src\E\///;
            my $target = "$dst/$rel";
            make_path(dirname($target));
            copy($File::Find::name, $target) or die "copy $File::Find::name -> $target: $!";
        },
        no_chdir => 1,
    }, $src);
    return;
}
