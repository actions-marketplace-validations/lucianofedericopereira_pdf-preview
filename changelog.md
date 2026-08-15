# pdf-preview

Every release, as it ships. This page is generated automatically from changelog.md — edit the markdown and reload to update it.

## v0.2.0 — August 15, 2026

- Fixed `pdf:`/`pdf-gallery:` markers hard-erroring whenever a file also contained `sigilbadges`' own `badge:`/`badge-row:` markers or `sigilmd`'s `$table.key`/`@table.key` references — all three tools share the same `<!--[[ ]]-->` bracket syntax with no namespace, so `pdf-preview` now recognizes and skips both siblings' (unambiguous) marker shapes instead of dying on them; `sigilbadges` and `sigilmd` were updated in turn to skip `pdf:`/`pdf-gallery:`, so a single README can now carry markers from any combination of the four projects in this suite
- Added the project site (`index.html`, `docs.html`, this changelog), `pdf-preview.svg` as the project logo, and a red site palette matching the corner-badge accent
- Added `assets/manual.pdf`, a real multi-page PDF (this project's own user manual) used to demonstrate the action against real, human-authored content rather than only a synthetic test fixture — its rendered preview is shown on the README and the docs site's live-demo section
- Fixed the `uses: lucianofedericopereira/pdf-preview@v1` pin in the README and docs that never matched any real tag — rewritten to `@v0.2`, matching the direct-tag-pin flow the rest of this suite uses pre-1.0
- Fixed the README's own grammar-documentation code blocks (`### Single preview`, `### Gallery`, `## Example`) using real, unescaped `<!--[[ ... ]]-->` marker syntax with placeholder paths — the scanner has no notion of Markdown fences, so running the action against this repo's own README for the first time hard-erred on `path/to/file.pdf` not existing. Now written as `<!-- [[ ... ]] -->` (extra inner spaces), the same illustrative-marker convention `sigilbadges` already uses for the same reason

## v0.1.0 — August 15, 2026

- Added `pdfpreview.pl`: a single core-Perl script that scans a Markdown file for `<!--[[ pdf: ... ]]-->` and `<!--[[ pdf-gallery: ... ]]-->` marker comments, rasterizes the first page of each referenced PDF with `pdftoppm` (poppler-utils), and splices a clickable preview `<img>` back into the file in place — no template language, no CPAN dependencies
- Added the preview-path convention: a PDF at `<dir>/<name>.pdf` always previews to `<dir>/<preview-dir>/<name>.png`, a sibling folder inside the PDF's own directory
- Added optional thumbnail decoration via ImageMagick — a configurable border color and a small red "PDF" corner badge — with deterministic, byte-identical output (timestamp metadata stripped) so re-renders and `--check` mean what they say
- Added `pdf-gallery:` for a recursive, sorted harvest of every PDF under a directory, each with its own caption and link
- Added `--check` for CI: exits non-zero without writing anything when the file or any preview PNG is out of date
- Added `action.yml`, a composite GitHub Action wrapping the script — no interpreter setup step, since GitHub-hosted runners ship Perl natively; installs `poppler-utils`/`imagemagick` via `apt-get` as a fallback
- Added a CI workflow (`test.yml`) running the unit test suite plus a self-test job: stage a fixture workspace, run the composite action, diff against a committed "after" fixture, confirm every preview PNG landed at its conventional path, and re-run with `check: true` to prove idempotency
- Added a fixture-based test suite (`perl t/run.pl`) covering the happy path, idempotency, `--check` on both fresh and stale input, five distinct error cases, and rendering with decoration disabled
