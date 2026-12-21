# Lucid Syntax Definition Format

Lucid syntax definitions are UTF-8 text files with the `.lucid-syntax` extension.
They describe regular-expression rules grouped into named contexts. Regular
expressions use the syntax accepted by Apple's `NSRegularExpression` (ICU).

Blank lines and lines whose first non-whitespace character is `#` are ignored.
Fields in rules are separated by literal tab characters. Metadata and context
declarations use ordinary spaces or tabs. In the examples below, `<TAB>` means
one literal tab and is only a visual marker.

## Metadata

Metadata appears before the contexts it describes:

```text
name: C
scope: source.c
extensions: c, h
filenames: Makefile, .gitattributes
priority: 5
first_line_match: ^#!.*\bc\b
hidden: false
include: ./Shared.lucid-syntax

context main
```

Supported keys are `name`, `scope`, `extensions` (also `extension`),
`filenames` (also `filename`), `priority`, `first_line_match`, `hidden`, and
`include`. Extensions and filenames are matched case-insensitively. Includes
are paths relative to the containing syntax file; an absolute path is also
accepted. Included main-context rules are appended after local main rules.

Variables can be declared anywhere outside a rule:

```text
variable identifier [A-Za-z_][A-Za-z0-9_]*
```

Use a variable in a pattern as `{{identifier}}`. References can be nested, up
to 32 expansion passes.

## Contexts and rules

Every syntax has a `main` context. Declare other contexts with `context name`.
Rules are tested in declaration order at the earliest matching position.
An `include name` line inside a context inserts the rules from that context at
that location. Includes can refer to contexts from an included syntax file.

Simple rules use tab-separated fields:

```text
rule<TAB>pattern<TAB>scope<TAB>option=value
match<TAB>pattern<TAB>scope<TAB>option=value
```

`rule` and `match` are aliases. Use `-` as the scope to leave the match
unscoped. Supported options are:

- `captures=1:scope,2:scope` assigns scopes to one-based capture groups.
- `push=context` pushes a context after the match.
- `set=context` replaces the current context after the match.
- `pop=1` pops the current context after the match.

The `pop` shorthand also accepts `pop` or `pop pattern` and creates an
unscoped rule that pops the current context when the pattern matches.

## Regions

Regions keep a context active between begin and end patterns:

```text
region<TAB>begin-pattern<TAB>end-pattern<TAB>scope<TAB>option=value
```

The scope covers the region. `begin=scope` and `end=scope` can override the
delimiter scopes; `meta=scope` overrides the region scope. Use `-` to suppress
a scope. Additional options are:

- `end_captures=1:scope,...` scopes capture groups in the end delimiter.
- `end_ref=N` uses capture group N from the begin match to replace `\1` in the
  end pattern. The captured text is escaped before insertion.
- `escape=character` scopes an escape character and the following character.
  `\`, `\t`, `\s`, and `\n` represent backslash, tab, space, and newline.
- `escape_scope=scope` changes the escape scope.
- `content=context` adds that context's rules inside the region.
- `embed=scope` adds the rules for another syntax inside the region.
- `embed_ref=N` selects an embedded syntax from capture group N in the begin
  match. Common language labels such as `c`, `cpp`, `objc`, `yaml`, and
  `markdown` are mapped to their syntax scopes.
- `line=true` ends the region at the current line. An end pattern of `$` or
  `\n` also makes a region line-scoped.
- `continuation=character` keeps a line-scoped region open when the line ends
  with that character. `continuation=true` uses backslash.
- `push=context` pushes a context inside the region.

For example:

```text
context strings
region<TAB>"<TAB>"<TAB>string.quoted.double<TAB>escape=\\<TAB>line=true
```

`pair` is a compact paired-delimiter form:

```text
pair<TAB>begin-pattern<TAB>end-pattern<TAB>scope<TAB>escape-character
```

## Diagnostics

Malformed patterns and rules are skipped and reported in `LucidSyntax.warnings`.
The application logs warnings while loading bundled definitions. Keep new
definitions warning-free and add parser/highlighter cases to
`tests/SyntaxTests.m`.
