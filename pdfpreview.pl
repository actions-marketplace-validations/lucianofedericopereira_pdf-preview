#!/usr/bin/env perl

# pdfpreview -- PDF first-page PNG previews inserted into README.md via marker
# comments, in the same spirit as sigilmd: no template language, no CPAN
# dependencies, one Perl script. Rendering itself shells out to `pdftoppm`
# (poppler-utils) since no core Perl module rasterizes PDF pages; decoration
# (border/badge) shells out to ImageMagick's `convert`/`composite` and
# degrades gracefully when unavailable.
#
# Grammar:
#   <!--[[ pdf: path/to/file.pdf ]]-->...<!--/-->   single preview + link
#   <!--[[ pdf-gallery: path/to/dir ]]-->...<!--/--> recursive gallery of all
#                                                     PDFs found under dir
#
# See README.md in this repo for the full spec.

use strict;
use warnings;
use Getopt::Long qw(GetOptions);
use File::Basename qw(dirname basename);
use File::Path qw(make_path);
use File::Find qw(find);
use File::Temp qw(tempdir);
use FindBin qw($Bin);

my $file          = 'README.md';
my $preview_dir   = 'preview';
my $width         = 180;
my $border_color  = '#e1e4e8';
my $badge         = 1;
my $check         = 0;

GetOptions(
    'file=s'          => \$file,
    'preview-dir=s'   => \$preview_dir,
    'width=i'         => \$width,
    'border-color=s'  => \$border_color,
    'badge!'          => \$badge,
    'check'           => \$check,
) or die "pdfpreview: bad arguments\n";

die "pdfpreview: file not found: $file\n" unless -e $file;

use constant RETINA_SCALE => 2;
my $BADGE_ASSET = "$Bin/assets/pdf-badge.png";

my $original = slurp_text($file);
my $content  = $original;

# ---------------------------------------------------------------------------
# Locate every <!--[[ ... ]]--> opening marker, in order, with byte offsets.
# (Same scan/pair/inline-detection technique as sigilmd.)
# ---------------------------------------------------------------------------

my @markers;
while ($content =~ /<!--\[\[\s*(.*?)\s*\]\]-->/gs) {
    push @markers, {
        raw        => $1,
        open_start => $-[0],
        open_end   => $+[0],
    };
}

for my $i (0 .. $#markers) {
    my $m          = $markers[$i];
    my $window_end = ($i < $#markers) ? $markers[$i + 1]{open_start} : length($content);
    my $window     = substr($content, $m->{open_end}, $window_end - $m->{open_end});

    if ($window =~ /<!--\/-->/) {
        $m->{body_end}  = $m->{open_end} + $-[0];
        $m->{close_end} = $m->{open_end} + $+[0];
        $m->{body}      = substr($content, $m->{open_end}, $m->{body_end} - $m->{open_end});
        $m->{has_close} = 1;
    }
    else {
        $m->{has_close} = 0;
        $m->{body}      = '';
    }

    my $prev_nl     = rindex($content, "\n", $m->{open_start} - 1);
    my $line_prefix = substr($content, $prev_nl + 1, $m->{open_start} - $prev_nl - 1);
    $m->{inline}    = ($line_prefix =~ /\S/) ? 1 : 0;
}

# ---------------------------------------------------------------------------
# Pass 1: classify every marker, validate its target, and collect the set of
# PDFs that need rendering.
# ---------------------------------------------------------------------------

my %jobs; # pdf path => 1

for my $m (@markers) {
    my $raw = $m->{raw};

    if ($raw =~ /^pdf\s*:\s*(.+)$/) {
        my $path = $1;
        die "pdfpreview: '$path' referenced by 'pdf:' does not look like a PDF file (expected .pdf)\n"
            unless $path =~ /\.pdf$/i;
        die "pdfpreview: file not found: '$path' (referenced by 'pdf: $path')\n"
            unless -f $path;
        $m->{type} = 'pdf';
        $m->{pdf}  = $path;
        $jobs{$path} = 1;
    }
    elsif ($raw =~ /^pdf-gallery\s*:\s*(.+)$/) {
        my $dir = $1;
        die "pdfpreview: directory not found: '$dir' (referenced by 'pdf-gallery: $dir')\n"
            unless -d $dir;
        my @found;
        find({
            wanted => sub { push @found, $File::Find::name if -f && /\.pdf$/i; },
            no_chdir => 1,
        }, $dir);
        @found = sort @found;
        die "pdfpreview: no PDF files found under '$dir' (referenced by 'pdf-gallery: $dir')\n"
            unless @found;
        $m->{type}  = 'gallery';
        $m->{pdfs}  = \@found;
        $jobs{$_} = 1 for @found;
    }
    elsif ($raw =~ /^badge(?:-row)?:/ || $raw =~ /^badge-row$/) {
        # sigilbadges' own marker syntax (<!--[[ badge: ... ]]--> / <!--[[
        # badge-row: ... ]]-->) shares this exact <!--[[ ]]--> bracket
        # convention with no namespace to tell tools apart. Left untouched
        # -- unambiguous since pdf-preview has no marker starting with
        # 'badge', so skipping it can't mask a real pdf-preview typo.
        $m->{type} = 'foreign';
    }
    elsif ($raw =~ /^\@?\$[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*/) {
        # sigilmd's own reference syntax (<!--[[ $table.key ]]--> / <!--[[
        # @table.key ]]-->) -- same rationale as above. Its table-*declare*
        # markers (a bare identifier) are NOT whitelisted here, since that
        # shape is indistinguishable from a mistyped 'pdf:'/'pdf-gallery:'
        # marker and should still hard-error.
        $m->{type} = 'foreign';
    }
    else {
        die "pdfpreview: unrecognized marker '<!--[[ $raw ]]-->' -- expected 'pdf: <path>' or 'pdf-gallery: <dir>'\n";
    }
}

# ---------------------------------------------------------------------------
# Render every distinct PDF exactly once. Rendering always happens (even in
# --check mode, to know what "correct" looks like) but disk writes of the
# preview PNGs are skipped in --check mode.
# ---------------------------------------------------------------------------

my $have_pdftoppm = defined which('pdftoppm');
if (%jobs && !$have_pdftoppm) {
    die "pdfpreview: 'pdftoppm' not found -- install poppler-utils (e.g. apt-get install -y poppler-utils)\n";
}

my $have_imagemagick = defined(which('convert')) && defined(which('composite'));
my $warned_no_imagemagick = 0;
my $want_decoration = ($badge || $border_color ne '');

my %preview_path_of;   # pdf path => computed preview png path
my %preview_changed;   # preview png path => 1 if bytes differ from what's on disk

for my $pdf (sort keys %jobs) {
    my $preview_path = preview_path_for($pdf, $preview_dir);
    $preview_path_of{$pdf} = $preview_path;

    my $png_bytes = render_preview($pdf, $width * RETINA_SCALE);

    my $existing = -f $preview_path ? slurp_bytes($preview_path) : undef;
    my $changed  = (!defined $existing) || ($existing ne $png_bytes);
    $preview_changed{$preview_path} = $changed;

    if ($changed && !$check) {
        make_path(dirname($preview_path));
        write_bytes($preview_path, $png_bytes);
    }
}

# ---------------------------------------------------------------------------
# Pass 2: build expected replacement text for each marker and splice it in,
# back-to-front so earlier offsets stay valid.
# ---------------------------------------------------------------------------

for my $m (reverse @markers) {
    next if $m->{type} eq 'foreign';

    my $generated;

    if ($m->{type} eq 'pdf') {
        $generated = render_link($m->{pdf}, $preview_path_of{$m->{pdf}});
    }
    else {
        my @cards = map { render_link($_, $preview_path_of{$_}, 1) } @{ $m->{pdfs} };
        $generated = "<p align=\"center\">\n" . join("\n", @cards) . "\n</p>";
    }

    my $replacement = $m->{inline} ? $generated : "\n$generated\n";
    $replacement .= '<!--/-->' unless $m->{has_close};

    my $splice_start = $m->{open_end};
    my $splice_end   = $m->{has_close} ? $m->{body_end} : $m->{open_end};
    substr($content, $splice_start, $splice_end - $splice_start) = $replacement;
}

# ---------------------------------------------------------------------------
# Write or check.
# ---------------------------------------------------------------------------

my $any_preview_changed = grep { $_ } values %preview_changed;
my $readme_changed      = ($content ne $original);

if ($check) {
    if ($readme_changed || $any_preview_changed) {
        print "pdfpreview: out of date -- run without --check to regenerate\n";
        print "  - $file needs updating\n" if $readme_changed;
        for my $p (sort keys %preview_changed) {
            print "  - $p needs updating\n" if $preview_changed{$p};
        }
        exit 1;
    }
    print "pdfpreview: $file and all previews are up to date\n";
    exit 0;
}

if ($readme_changed) {
    write_text($file, $content);
    print "pdfpreview: wrote $file\n";
}
my $written = grep { $_ } values %preview_changed;
print "pdfpreview: wrote $written preview PNG(s)\n" if $written;
print "pdfpreview: everything already up to date\n" unless $readme_changed || $written;

exit 0;

# ---------------------------------------------------------------------------
# Helpers.
# ---------------------------------------------------------------------------

sub which {
    my ($bin) = @_;
    for my $dir (split /:/, $ENV{PATH} // '') {
        return "$dir/$bin" if -x "$dir/$bin";
    }
    return undef;
}

sub preview_path_for {
    my ($pdf, $preview_dir_name) = @_;
    my $dir  = dirname($pdf);
    my $base = basename($pdf);
    (my $stem = $base) =~ s/\.pdf$//i;
    my $prefix = ($dir eq '.') ? '' : "$dir/";
    return "${prefix}${preview_dir_name}/${stem}.png";
}

sub stem_of {
    my ($pdf) = @_;
    my $base = basename($pdf);
    (my $stem = $base) =~ s/\.pdf$//i;
    return $stem;
}

sub render_preview {
    my ($pdf, $render_width) = @_;

    my $tmpdir = tempdir(CLEANUP => 1);
    my $prefix = "$tmpdir/thumb";

    system('pdftoppm', '-png', '-f', '1', '-l', '1', '-singlefile',
           '-scale-to-x', $render_width, '-scale-to-y', '-1', $pdf, $prefix) == 0
        or die "pdfpreview: pdftoppm failed rendering '$pdf'\n";

    my $png = "$prefix.png";
    die "pdfpreview: pdftoppm did not produce output for '$pdf'\n" unless -f $png;

    if ($want_decoration) {
        if ($have_imagemagick) {
            # -strip and png:exclude-chunk=date,time matter for determinism:
            # ImageMagick otherwise embeds a current-timestamp tIME/tEXt
            # chunk, which would make every render byte-different and
            # defeat the idempotency / --check comparisons below.
            if ($border_color ne '') {
                system('convert', $png, '-strip', '-define', 'png:exclude-chunk=date,time',
                       '-bordercolor', $border_color, '-border', '2', $png) == 0
                    or die "pdfpreview: convert (border) failed for '$pdf'\n";
            }
            if ($badge) {
                system('composite', '-strip', '-define', 'png:exclude-chunk=date,time',
                       '-gravity', 'southeast', '-geometry', '+8+8',
                       $BADGE_ASSET, $png, $png) == 0
                    or die "pdfpreview: composite (badge) failed for '$pdf'\n";
            }
        }
        elsif (!$warned_no_imagemagick) {
            print STDERR "pdfpreview: warning: 'convert'/'composite' (ImageMagick) not found -- skipping border/badge\n";
            $warned_no_imagemagick = 1;
        }
    }

    return slurp_bytes($png);
}

sub render_link {
    my ($pdf, $preview_path, $with_caption) = @_;
    my $stem  = html_escape(stem_of($pdf));
    my $href  = html_escape($pdf);
    my $src   = html_escape($preview_path);
    my $img   = qq{<img src="$src" width="$width" alt="$stem">};
    return $with_caption
        ? qq{<a href="$href">$img<br><sub>$stem</sub></a>}
        : qq{<a href="$href">$img</a>};
}

sub html_escape {
    my ($s) = @_;
    $s =~ s/&/&amp;/g;
    $s =~ s/</&lt;/g;
    $s =~ s/>/&gt;/g;
    $s =~ s/"/&quot;/g;
    return $s;
}

sub slurp_text {
    my ($path) = @_;
    open my $fh, '<', $path or die "pdfpreview: cannot read $path: $!\n";
    local $/;
    my $data = <$fh>;
    close $fh;
    return defined $data ? $data : '';
}

sub write_text {
    my ($path, $data) = @_;
    open my $fh, '>', $path or die "pdfpreview: cannot write $path: $!\n";
    print {$fh} $data;
    close $fh;
    return;
}

sub slurp_bytes {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "pdfpreview: cannot read $path: $!\n";
    local $/;
    my $data = <$fh>;
    close $fh;
    return defined $data ? $data : '';
}

sub write_bytes {
    my ($path, $data) = @_;
    open my $fh, '>:raw', $path or die "pdfpreview: cannot write $path: $!\n";
    print {$fh} $data;
    close $fh;
    return;
}
