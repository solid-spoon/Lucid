# Lucid

A fast, lightweight native code editor for macOS written in Objective-C.

## Features

- Pure Objective-C and AppKit UI with zero external dependencies
- Custom `.lucid-syntax` highlighting engine with context stacks, captures,
  includes, variables, and embedded syntaxes
- Syntax definitions for C, C++, Objective-C, Objective-C++, Markdown, YAML,
  Makefile, Git Config, and Plain Text (plus nested highlighting inside
  Markdown fenced code blocks)
- File tree sidebar with open, move, and delete support
- Smart auto-indentation, native find bar (`Cmd + F`), and built-in theme
- Save, build, and run Objective-C files (`Cmd + R`) via `clang`
- CLI launcher (`lc`)

## Project Layout

- `src/` — application entry point
- `src/Syntax/` — parser, highlighter, theme, and syntax registry
- `src/UI/` — editor, file tree sidebar, and main window
- `Resources/Syntaxes/` — active `.lucid-syntax` definitions bundled into the app
- `tests/` — Foundation runtime tests for the parser and highlighter
- `docs/` — project documentation, including the syntax definition format

`Resources/old/` contains upstream Sublime Text syntax references used during
development. It is excluded from the application bundle.

## Build & Install

Requires macOS 11 or later and the Xcode command line tools (`clang` and `make`).

```bash
make install
```

## Usage

```bash
lc main.m
```

## Testing

The parser and highlighter tests use the macOS Foundation framework:

```bash
clang -fobjc-arc -framework Foundation -Isrc/Syntax tests/SyntaxTests.m \
  src/Syntax/LucidSyntax.m src/Syntax/LucidHighlighter.m \
  -o /tmp/lucid-syntax-tests
/tmp/lucid-syntax-tests
```

To check the definitions copied into the app bundle, pass their directory:

```bash
/tmp/lucid-syntax-tests Lucid.app/Contents/Resources/Syntaxes
```

The build packages syntax definitions whenever they change. `Cmd + R` builds
and runs each process directly, keeps its temporary output separate, and stops
it if it runs longer than five minutes.

## License

Apache-2.0
