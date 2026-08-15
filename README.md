<p align="center"><img src="assets/pdf-preview.svg" alt="pdf-preview" width="140"></p>

<p align="center">Full docs -- searchable, available in 25 languages -- live at the GitHub Pages site below.</p>

<p align="center">
<!--[[ badge: id=read-the-docs logo=github message="Read the Docs" color=24292F style=for-the-badge link="https://lucianofedericopereira.github.io/pdf-preview/" ]]-->
<a href="https://lucianofedericopereira.github.io/pdf-preview/"><img src="assets/badges/read-the-docs.svg" alt="Read the Docs"></a>
<!--/-->
</p>

# pdf-preview

Insert clickable PDF-first-page PNG previews into `README.md` using marker
comments. No template language, no CPAN dependencies, one Perl script.

```yaml
- uses: lucianofedericopereira/pdf-preview@v0.2
  with:
    file: README.md          # default
    preview-dir: preview     # default -- see "The preview convention" below
    width: '180'              # display width in px
    border-color: '#e1e4e8'  # set '' to disable the border
    badge: 'true'             # composite a small red "PDF" corner badge
    check: 'false'            # set 'true' in CI to fail on stale docs instead of writing
```

## See it in action

The thumbnail below isn't a mockup: it's `assets/manual.pdf` (this project's own
user manual) rendered by `pdfpreview.pl` itself and checked into this repo — the
same output you get on your own README.

<!--[[ pdf: assets/manual.pdf ]]-->
<a href="assets/manual.pdf"><img src="assets/preview/manual.png" width="180" alt="manual"></a>
<!--/-->

## Why this exists

Most "render a preview" actions are npm packages with a dependency tree that
will not still resolve in ten years. `pdf-preview` is a single Perl script
with zero non-core CPAN dependencies, run directly with the `perl` already
present on every GitHub-hosted runner. Rasterizing a PDF page needs an
external tool no core Perl (or Python) module provides, so the script shells
out to `pdftoppm` (poppler-utils) for that one step, and to ImageMagick's
`convert`/`composite` for the optional border and badge -- both preinstalled
on GitHub-hosted Ubuntu runners, and the action installs them via `apt-get`
as a fallback otherwise. Everything else -- the marker grammar, the file
scanning, the idempotent rewriting -- is core Perl, following the same bet
[`sigilmd`](https://github.com/lucianofedericopereira/sigilmd) makes: code
written for this action today is expected to still run unmodified decades
from now.

## The grammar

Everything lives inside `<!-- -->` HTML comments, so none of it renders on
GitHub. There are exactly two kinds of marker.

### Single preview

```
<!-- [[ pdf: path/to/file.pdf ]] -->
<a href="path/to/file.pdf"><img src="path/to/preview/file.png" width="180" alt="file"></a>
<!--/-->
```

- The path is relative to the working directory the action runs from
  (typically the repository root). It must exist and end in `.pdf`
  (case-insensitive) -- otherwise it's a hard error.
- Clicking the thumbnail opens the PDF itself.

### Gallery (recursive harvest)

```
<!-- [[ pdf-gallery: papers/ ]] -->
<p align="center">
<a href="papers/a.pdf"><img src="papers/preview/a.png" width="180" alt="a"><br><sub>a</sub></a>
<a href="papers/sub/b.pdf"><img src="papers/sub/preview/b.png" width="180" alt="b"><br><sub>b</sub></a>
</p>
<!--/-->
```

- Recursively finds every `*.pdf` under the given directory (including
  nested subfolders), sorted by path for a stable, deterministic order.
- The directory must exist and contain at least one PDF -- otherwise it's a
  hard error. An empty gallery is treated the same as a typo'd path: better
  to fail loudly than silently render nothing.
- Each thumbnail gets its own caption (the filename without `.pdf`) and its
  own link to its own PDF.
- The row is plain inline `<a>`/`<img>` tags inside `<p align="center">` --
  no custom CSS. GitHub's own stylesheet caps images at `max-width:100%`,
  and inline elements wrap naturally, so the gallery reflows responsively
  (more thumbnails per row on wide screens, fewer on mobile) without any
  media queries.

### Shared behavior

- On first run, the closing `<!--/-->` doesn't need to exist yet --
  `pdf-preview` writes it for you. On every later run, it replaces only
  what's between the two markers, leaving both markers themselves untouched.
- If a marker sits alone on its own line, generated content is inserted as
  its own block. If it has other text before it on the same line, generated
  content is spliced in on that same line instead.
- An unrecognized marker body is a hard error naming the file and showing
  the two forms it expected.

## The preview convention

For a PDF at `<dir>/<name>.pdf`, its preview PNG always lives at
`<dir>/<preview-dir>/<name>.png` -- a sibling folder inside the PDF's own
directory, named by the `preview-dir` input (default `preview`). This
applies uniformly whether the PDF was reached through a `pdf:` marker or
discovered by a `pdf-gallery:` scan, and however deep the PDF is nested:

| PDF | Preview (default `preview-dir: preview`) |
|---|---|
| `assets/report.pdf` | `assets/preview/report.png` |
| `papers/2024/a.pdf` | `papers/2024/preview/a.png` |
| `report.pdf` (repo root) | `preview/report.png` |

Rendering is deterministic: the same PDF, `width`, `border-color`, and
`badge` setting always produce byte-identical PNGs (ImageMagick's timestamp
metadata is explicitly stripped for this reason). That's what makes `check`
mode meaningful -- see below.

## Why no hover effect

An earlier idea was a hover-to-reveal effect on each thumbnail. It's left
out on purpose: GitHub strips `<style>` tags and `style="..."` attributes
from a rendered README, and an image referenced via `<img src="...">` --
PNG or SVG -- is rendered in a non-interactive mode that doesn't respond to
`:hover` even if the image file's own internal CSS defines it. That's a
platform constraint, not a missing feature here; faking it would just be a
static image that quietly doesn't do what it looks like it should. The
`badge` and `border-color` options exist instead as an always-visible,
zero-JavaScript way to make thumbnails read clearly as "this is a PDF."
(A real hover effect becomes possible if this is ever served from a hosted
docs site with unsanitized HTML/CSS instead of a plain GitHub README --
a different deliverable from what this action produces.)

## Example

```
## Report

<!-- [[ pdf: assets/report.pdf ]] -->
<!--/-->

## Papers

<!-- [[ pdf-gallery: assets/papers ]] -->
<!--/-->
```

## CI usage (fail on stale docs)

```yaml
- uses: lucianofedericopereira/pdf-preview@v0.2
  with:
    check: 'true'
```

Exits non-zero without writing anything if a PDF was added, removed, or
changed without regenerating `README.md` and its previews to match.

## License

MIT
