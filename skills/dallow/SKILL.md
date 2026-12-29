---
name: dallow
description: Use the dallow CLI to audit a Dart or Flutter package for dead code, dependency drift, circular imports, duplication and complexity. Use it to measure code health, generate a score badge or gate a pull request.
allowed-tools: Read, Edit, Glob, Grep, Bash(dallow *), Bash(dart *), Bash(flutter *)
argument-hint: [path-or-check]
---

# dallow for Dart and Flutter

[dallow](https://pub.dev/packages/dallow) checks Dart and Flutter packages
and reports a health score from 0 to 100. See the
[project README](https://github.com/LeeMatthewHiggins/dallow) for how the
checks and scoring work.

## Before running

1. Install with Dart 3.11 or later using `dart pub global activate dallow`.
   Check the installed version with `dallow --version`.
2. Run `dart pub get` or `flutter pub get` in the target package. Unresolved
   imports can cause exit `78`.
3. Generate any missing source files using the project's build command,
   such as `dart run build_runner build`.

## Commands

```sh
dallow analyze [path]      # every check (default path: current directory)
dallow init [path]         # create a starter dallow.yaml
dallow config [path]       # print resolved YAML settings and their source
dallow fix [path] --dry-run # preview fixes without changing files
dallow dead-code [path]    # unreachable symbols and members
dallow deps [path]         # pubspec.yaml against actual imports
dallow circular [path]     # import cycles
dallow boundaries [path]   # import and export rules from dallow.yaml
dallow duplication [path]  # duplicated token blocks
dallow complexity [path]   # cyclomatic and cognitive complexity
```

Use `--format json` for machine-readable reports. Progress goes to stderr.
Use `--fail-on never` to collect findings without failing on their severity.

```sh
dallow analyze . --format json --fail-on never
```

For a monorepo (melos, a pub workspace or nested packages), add `-r` to
analyse each member separately. Both `--workspace` and `--changed-workspaces`
imply `-r` and select members before analysis. If `--workspace` patterns
match no packages, dallow lists the available packages and exits `64`.
If no selected member changed, `--changed-workspaces` exits `0` and leaves
any baseline untouched. Changes to the root `dallow.yaml`,
`analysis_options.yaml` or `pubspec.yaml` count for every selected member.

```sh
dallow analyze . --workspace 'packages/*' --workspace '!packages/demo' --changed-workspaces origin/main --format json
```

## Output

This sample shows one warning from `dallow dead-code . --format json`.

```json
{
  "summary": {"total": 1, "error": 0, "warning": 1, "info": 0},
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

`file` is relative to the package root. `file`, `line` and `symbol` are
optional. A `-r` run adds `package`, the member's path in the workspace.
Read the numeric `score` and string `grade` directly from each
`project-health` finding.

## Hotspots

To prioritise refactoring, rank files by commits times summed complexity.
The JSON `hotspots` array holds `file`, `commits`, `complexity` and `score`.
Use a Git checkout with enough history for the chosen window.

```sh
dallow complexity . --hotspots --since '90 days ago' --min-commits 2 --top 5 --format json
```

## Score badge

Use `analyze` to create or refresh a [score badge](https://github.com/LeeMatthewHiggins/dallow#score-badge)
for one package.

```sh
dallow analyze . --badge dallow.svg --fail-on never
```

The SVG shows the full package score and grade after inline suppressions and before
`--changed-since` or `--baseline`. Relative paths start in the working
directory. dallow creates missing parent directories and still prints the
usual report. To display the badge, commit the SVG alongside the README
and embed it with this Markdown.

```md
[![Dallow score](dallow.svg)](https://pub.dev/packages/dallow)
```

Use a separate command per package and a path ending in `.svg`. The badge
command exits `64` if you pass `--recursive` or `--write-baseline`, disable
`project-health` in `rules`, or give an invalid or unwritable path.

## Finding kinds and what to do

| Kind | Meaning | Action |
| --- | --- | --- |
| `dead-code` | A symbol no entrypoint reaches | Verify usage before removal |
| `unparseable-pubspec` | Invalid package manifest | Fix the reported `pubspec.yaml` and rerun the skipped package |
| `unused-file` | A file with no reachable declarations | Check imports and entrypoints before removing it |
| `unused-dependency` | Declared in `pubspec.yaml` with no detected import | Check for tools, assets and conditional imports before removal |
| `unused-dev-dependency` | A dev dependency with no detected use | Check for builders, lints and CLI tools before removal |
| `test-only-dependency` | A regular dependency used only outside `lib/`, `bin/`, `hook/` and `web/` | Check for runtime uses before moving to `dev_dependencies` |
| `missing-dependency` | Imported, not declared | Add it to `pubspec.yaml` |
| `misplaced-dependency` | A dev-dependency imported from `lib/` | Move it to `dependencies` |
| `circular-import` | A cycle of imports or exports | Check for barrel files before changing the imports |
| `boundary-violation` | A forbidden dependency or an unassigned file | Use an allowed API or review the configured zones |
| `duplicate-code` | A token block repeated elsewhere | Extract the shared code if it is real logic |
| `high-complexity` | A function over the complexity limit | Simplify the branches or split the function |
| `project-health` | The package's score and grade | Report both |
| `unresolved-source` | A file or import could not be resolved | Run `pub get`, then run dallow again |
| `unused-ignore` | A `dallow-ignore` comment that suppressed nothing | Delete the comment |

## Acting on dead code

Preview `dallow fix . --dry-run` before applying `dallow fix .`. It handles
simple unused dependencies and unreferenced private functions, methods
and constants in one package. Check tool and asset dependencies before
applying. Run `pub get`, analysis and tests after edits.

Verify findings before deleting code.

1. Use `-r` without package filters to include all sibling callers.
   Verify references in code outside the analysed workspace.
2. Preserve symbols used by reflection, code generation or native code.
   Use `@pragma('vm:entry-point')` for VM entrypoints. For annotations
   recognised by a framework, configure `dead-code.used-annotations`.
3. Delete in small batches, then run `dart analyze` and the tests.
4. Run dallow again to find code used only by the removed symbols.

A field that is assigned but never read is reported as dead.

## Gating a pull request

To check files changed on the branch, make sure the base ref and its
history are available. This includes existing findings in those files,
plus package-wide and `pubspec.yaml` findings.

```sh
dallow analyze . --changed-since origin/main --fail-on warning
```

To accept a known backlog, record a baseline once and use it in CI.

```sh
dallow analyze . --write-baseline .dallow-baseline.json
dallow analyze . --baseline .dallow-baseline.json --fail-on warning
```

## Options

| Flag | Purpose |
| --- | --- |
| `--format` | `console`, `json`, `markdown`, `sarif`, `github-annotations` or `codeclimate` |
| `--badge` | Write a score badge to `<file.svg>` (`analyze` only) |
| `--fail-on` | Exit `1` at or above `error` (default), `warning` or `info`. Use `never` to collect findings only |
| `--recursive` | Analyse every package in a monorepo (`-r`) |
| `--workspace` | Select members by name or path glob. Repeat to combine and prefix with `!` to exclude |
| `--changed-workspaces` | Analyse members touched in `<ref>...HEAD` |
| `--config` | Use this file instead of the package's `dallow.yaml` |
| `--changed-since` | Filter source files using the merge base of a Git ref and HEAD |
| `--baseline` | Ignore the findings recorded in a baseline file |
| `--write-baseline` | Record current findings as a baseline and exit `0` |
| `--hotspots` | Rank files in `complexity` reports (console, Markdown or JSON) |
| `--since` | Git date for hotspot history (default six months ago) |
| `--min-commits` | Minimum commits per hotspot (default 1) |
| `--top` | Maximum hotspots to show (default 10) |
| `--max-complexity` | Cyclomatic complexity limit (default 10) |
| `--max-cognitive` | Cognitive complexity limit (default 15). Affects findings and CI only |
| `--min-block-size` | Minimum duplicated block, in tokens (default 50) |
| `--min-lines` | Minimum line span for each copy (default 1) |
| `--threshold` | Fail when `summary.duplicationPercent` exceeds this limit (0–100), even with `--fail-on never` |
| `--max-cycle-size` | Skip cycles larger than this many files |
| `--include-tests` | Scan test directories for duplication too |
| `--include-generated` | Report findings in generated code too |
| `--allow-unresolved` | Analyse despite unresolved source, reporting each gap |
| `--report-unused-ignores` | Report `dallow-ignore` comments that suppressed nothing |

## Configuration

Settings that should persist belong in `dallow.yaml` at the package root.
Flags override it. Every key is optional, and an unknown key is an error.

Use `dallow init` to create a commented starter. An existing file is left
untouched and the command exits `64`. Run `dallow config` with the same
settings flags as the check to see their effect. `--config` selects a file,
otherwise the package file takes priority over the workspace file.
Declared pub and melos members inherit that fallback even when checked
directly. `dallow config -r` shows each member with the shared workspace
`fail-on` and duplication threshold.

```yaml
exclude:
  - lib/l10n/**
fail-on: warning
rules:
  circular-import: off      # error | warning | info | off, per finding kind
entry: [lib/src/hooks/**]
dead-code:
  used-annotations: [RoutePage, injectable]
overrides:
  - files: [lib/src/experimental/**]
    rules: {dead-code: info}
dependencies:
  ignore: [build_runner]
duplication:
  min-block-size: 50
  min-lines: 5
  threshold: 3
  exclude: [lib/data/**]
complexity:
  max-complexity: 15
  max-cognitive: 20
```

Set `boundaries.preset` to `layered` or `feature-first` for a standard
layout. For custom layouts, map `boundaries.zones` to glob lists and
`boundaries.rules` to the zones each may import.

Use `entry` for files called externally. Their symbols and dependencies stay
reachable. For each finding kind, the last matching rule in `overrides` wins.

Generated code (`*.g.dart`, `*.freezed.dart`, `gen-l10n` output, files with a
generated-code banner) and duplication in test directories are left out by
default.

## Suppressing one finding

Put the comment on the finding's line or the line above. Include a reason.

```dart
// dallow-ignore: dead-code called from native code
void _onNativeEvent() {}
```

`// dallow-ignore` alone suppresses every kind on its line and the next.
Use `// dallow-ignore-file: circular-import` anywhere in the reported file
for a finding without a line. To cover a block, put
`// dallow-ignore-start: duplicate-code` above it and `// dallow-ignore-end`
below it. Only findings that start in the range match. Both forms accept
comma-separated kinds. Omit the colon and list to suppress all kinds.
Use it only for a reviewed exception.

## Exit codes

| Code | Meaning |
| --- | --- |
| `0` | The command completed and any gates passed |
| `1` | A gate failed or files changed during `fix` |
| `64` | Invalid arguments, configuration, Git ref or baseline, or a badge or config write failure |
| `69` | No Dart SDK found |
| `70` | Unexpected analysis failure. See stderr for the path and error |
| `78` | Unresolved source. Run `pub get` and check the reported paths |

## Reporting to the user

Lead with the counts by kind and the health score. List dead code and
dependency findings in full, since they are directly actionable. Summarise
duplication and complexity by their largest items instead of listing
hundreds. Say which findings you verified by searching and which you did not.
