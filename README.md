# Practical Lua Programming — code formatting fix

This repository rebuilds the EPUB edition of *Practical Lua Programming* so that
the code samples are rendered as code: monospaced type, preserved indentation and
syntax highlighting.

It is a small, repeatable pipeline written in Ruby. The original EPUB is never
modified.

## What it does

1. Extracts the reference EPUB from `reference/` into `unzipped/`.
2. Finds the code blocks left behind by the original conversion and replaces
   them with semantic `<pre class="code"><code class="language-…">` markup.
3. Highlights the code with [Rouge](https://github.com/rouge-ruby/rouge).
4. Converts inline code spans to `<code>`.
5. Writes a shared `css/code.css`, declares it in the OPF manifest and links it
   from every chapter.
6. Repacks the book into `dist/`, keeping the `mimetype` entry first and
   uncompressed as the EPUB specification requires.

## Requirements

- Ruby 4.0.10 (pinned in `mise.toml`; run `mise install` if you use
  [mise](https://mise.jdx.dev/))
- Bundler
- The `zip` and `unzip` command-line tools

## Usage

1. Put the original EPUB in `reference/`. Use exactly one file:

   ```
   reference/
   └── Practical Lua Programming - Brynna Kevar.epub
   ```

2. Install the Ruby dependencies:

   ```sh
   bundle install
   ```

3. Run the pipeline:

   ```sh
   bundle exec ruby tools/normalize_code.rb
   ```

4. The rebuilt book is written to `dist/` with the **same file name** as the
   input:

   ```
   dist/Practical Lua Programming - Brynna Kevar.epub
   ```

   That file is ready to distribute.

### Options

| Flag | Effect |
| --- | --- |
| `--no-inline` | Only normalizes code blocks; leaves inline code untouched. |

## Output and intermediate directories

| Directory | Contents | Committed? |
| --- | --- | --- |
| `reference/` | Your copy of the original EPUB | No (ignored) |
| `unzipped/` | EPUB extracted by the script | No (ignored) |
| `build/` | Working copy that gets transformed | No (ignored) |
| `dist/` | Rebuilt EPUB, ready to share | Yes |

The script deletes and recreates `unzipped/` and `build/` on every run, so it is
safe to run it repeatedly.

## Validating the result

The script fails if any XHTML file is not well-formed XML and checks that the
extracted EPUB has the expected layout. For a full specification check, run
[EPUBCheck](https://github.com/w3c/epubcheck):

```sh
epubcheck "dist/Practical Lua Programming - Brynna Kevar.epub"
```

EPUBCheck requires Java.

## Repository layout

```
.
├── .gitignore
├── .rubocop.yml
├── Gemfile
├── Gemfile.lock
├── README.md
├── mise.toml
├── reference/          # original EPUB (not committed)
├── tools/
│   └── normalize_code.rb
└── dist/               # rebuilt EPUB
```

## Notes

- The original EPUB is not included in this repository. Place your own copy in
  `reference/` before running the script.
- The original EPUB is read-only: the script always starts from a fresh copy.
- The script assumes the Kindle Create layout used by this book
  (`OEBPS/xhtml` for chapters and `OEBPS/css` for stylesheets).
- Highlighting uses the GitHub theme from Rouge. Change the theme in
  `tools/normalize_code.rb` (`write_css`) if you prefer another one.
