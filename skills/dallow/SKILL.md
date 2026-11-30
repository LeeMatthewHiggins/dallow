---
name: dallow
description: Find dead code, dependency drift, circular imports, duplicated code and complexity hot spots in a Dart or Flutter package with the dallow CLI. Use when the user asks to find unused or dead code, clean up or audit a Dart codebase, check pubspec dependencies, find import cycles or duplication, measure complexity or code health, or gate a pull request on code quality.
allowed-tools: Read, Edit, Glob, Grep, Bash(dallow *), Bash(dart *), Bash(flutter *)
argument-hint: [path-or-check]
---

# dallow — codebase intelligence for Dart and Flutter

dallow is a command-line tool built on the Dart analyzer's resolved element
model. It reports what `dart analyze` does not: code no entrypoint can reach,
`pubspec.yaml` drift, import cycles, duplicated blocks and over-complex
functions, with a 0–100 health score.

Package: `dallow` on pub.dev. Source: <https://github.com/LeeMatthewHiggins/dallow>.

## Before running

1. Install once: `dart pub global activate dallow`. Check with
   `dallow --version`.
2. Resolve the target package: `dart pub get` (or `flutter pub get`).
   Without it dallow exits `78` instead of reporting from a broken graph.
3. If the package uses code generation and the generated files are not
   committed, run `dart run build_runner build` first.

## Commands

```sh
dallow analyze [path]      # every check (default path: current directory)
dallow dead-code [path]    # unreachable symbols and members
dallow deps [path]         # pubspec.yaml against actual imports
dallow circular [path]     # import cycles
dallow duplication [path]  # duplicated token blocks
dallow complexity [path]   # cyclomatic complexity and the health score
```

Always pass `--format json` when you will read the output yourself. Progress
messages go to stderr, so stdout is pure JSON.

```sh
dallow analyze . --format json --fail-on never
```

In a monorepo (melos, a pub workspace, or nested packages) add `-r`. Without
it only the root package is analysed.

## Output

```json
{
  "summary": {"total": 2, "error": 0, "warning": 2, "info": 0},
  "findings": [
    {
      "kind": "dead-code",
      "severity": "warning",
      "message": "Unused method 'Box.neverUnwrapped' is never referenced from any entrypoint.",
      "file": "lib/src/box.dart",
      "line": 13,
      "symbol": "Box.neverUnwrapped"
    }
  ]
}
```

`file` is relative to the package root. `line` and `symbol` are absent for
whole-package findings. A `-r` run adds `package`, the member package's path.

## Finding kinds and what to do

| Kind | Meaning | Action |
| --- | --- | --- |
| `dead-code` | A private or `lib/src` symbol no entrypoint reaches | Search for the symbol first, then delete it |
| `unused-dependency` | Declared in `pubspec.yaml`, never imported | Remove the entry |
| `missing-dependency` | Imported, not declared | Add it to `pubspec.yaml` |
| `misplaced-dependency` | A dev-dependency imported from `lib/` | Move it to `dependencies` |
| `circular-import` | Files that import each other | Usually a barrel file; break it only if asked |
| `duplicate-code` | A token block repeated elsewhere | Extract the shared code if it is real logic |
| `high-complexity` | A function over the complexity limit | Split it; errors are at twice the limit |
| `project-health` | The package's score and grade | Report it; nothing to fix directly |
| `unresolved-source` | A file or import could not be resolved | Run `pub get`, then run dallow again |
| `unused-ignore` | A `dallow-ignore` comment that suppressed nothing | Delete the comment |

## Acting on dead code

dallow prefers a miss to a false alarm, but check before deleting:

1. Search the whole repository for the symbol name, not just the package.
   dallow analyses one package at a time, so a `lib/src` symbol used only by
   a sibling package is reported.
2. Leave symbols used by reflection, a code generator whose output is not on
   disk, or native code. Annotate them with `@pragma('vm:entry-point')` or
   suppress them.
3. Delete in small batches, then run `dart analyze` and the tests.
4. Run dallow again: removing one symbol often exposes the code only it used.

A field that is assigned but never read is reported as dead.

## Gating a pull request

```sh
dallow analyze . --changed-since origin/main --fail-on warning
```

On a codebase with existing findings, record them once and gate on new ones:

```sh
dallow analyze . --write-baseline .dallow-baseline.json
dallow analyze . --baseline .dallow-baseline.json --fail-on warning
```

## Options

| Flag | Purpose |
| --- | --- |
| `--format` | `console`, `json`, `markdown` or `sarif` |
| `--fail-on` | Lowest severity that exits `1`: `error` (default), `warning`, `info`, `never` |
| `--recursive` | Analyse every package in a monorepo (`-r`) |
| `--config` | Use this file instead of the package's `dallow.yaml` |
| `--changed-since` | Report only findings in files changed since a git ref |
| `--baseline` | Ignore the findings recorded in a baseline file |
| `--write-baseline` | Record current findings as a baseline and exit `0` |
| `--max-complexity` | Complexity limit (default 10) |
| `--min-block-size` | Minimum duplicated block, in tokens (default 50) |
| `--max-cycle-size` | Skip cycles larger than this many files |
| `--include-tests` | Scan test directories for duplication too |
| `--include-generated` | Report findings in generated code too |
| `--allow-unresolved` | Analyse despite unresolved source, reporting each gap |
| `--report-unused-ignores` | Report `dallow-ignore` comments that suppressed nothing |

## Configuration

Settings that should persist belong in `dallow.yaml` at the package root.
Flags override it. Every key is optional, and an unknown key is an error.

```yaml
exclude:
  - lib/l10n/**
fail-on: warning
rules:
  circular-import: off      # error | warning | info | off, per finding kind
dependencies:
  ignore: [build_runner]
duplication:
  min-block-size: 50
  exclude: [lib/data/**]
complexity:
  max-complexity: 15
```

Generated code (`*.g.dart`, `*.freezed.dart`, `gen-l10n` output, files with a
generated-code banner) and duplication in test directories are left out by
default.

## Suppressing one finding

Put the comment on the finding's line or the line above, with a reason:

```dart
// dallow-ignore: dead-code called from native code
void _onNativeEvent() {}
```

`// dallow-ignore` alone suppresses every kind on that line. Use it for a
reviewed exception, not to make a gate pass.

## Exit codes

| Code | Meaning |
| --- | --- |
| `0` | Nothing at or above `--fail-on` |
| `1` | Findings at or above `--fail-on` |
| `64` | Usage error: bad flag, missing directory, invalid `dallow.yaml`, unknown git ref |
| `69` | No Dart SDK found |
| `78` | Source could not be resolved; run `pub get` |

## Reporting to the user

Lead with the counts by kind and the health score. List dead code and
dependency findings in full, since they are directly actionable. Summarise
duplication and complexity by their largest items instead of listing
hundreds. Say which findings you verified by searching and which you did not.
