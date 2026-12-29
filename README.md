# dallow

[![pub package](https://img.shields.io/pub/v/dallow.svg)](https://pub.dev/packages/dallow)
[![Dallow score](doc/dallow.svg)](#score-badge)
[![CI](https://github.com/LeeMatthewHiggins/dallow/actions/workflows/ci.yml/badge.svg)](https://github.com/LeeMatthewHiggins/dallow/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![style: very good analysis](https://img.shields.io/badge/style-very_good_analysis-B22C89.svg)](https://pub.dev/packages/very_good_analysis)

dallow checks Dart and Flutter packages for unreachable code, dependency
issues, import cycles, repeated code and complex functions. Run it alongside
`dart analyze` to see which symbols are unused across files, get a
[health score](#health-score) and catch new problems in CI.

[Add a score badge](#score-badge) · [Configure checks](#configuration) ·
[Gate a pull request](#pr-gate) · [See real projects](doc/open-source-runs.md)

## Install

Use Dart 3.11 or later, either standalone or bundled with Flutter. Install
dallow once, then run the checks from your project's root.

```sh
dart pub global activate dallow
dart pub get                 # For Flutter, use flutter pub get
dallow analyze .
```

If your shell can't find `dallow`, add the pub cache's `bin` directory to
`PATH` or run `dart pub global run dallow:dallow analyze .`. For projects
that generate Dart files, run the project's code generator first.

Use `dallow --version` to check the installed dallow and analyzer versions.
To try the latest source, run
`dart pub global activate --source git https://github.com/LeeMatthewHiggins/dallow`.

## Score badge

Generate an SVG in the same directory as your README.

```sh
dallow analyze . --badge dallow.svg --fail-on never
```

Add this Markdown to the README and commit both files.

```md
[![Dallow score](dallow.svg)](https://pub.dev/packages/dallow)
```

The badge shows the package's score out of 100 and its letter grade.
It works offline and contains no project details. Rerun the command to
refresh it. The SVG only changes when the score changes.

To catch a missing or stale badge in CI, compare a fresh render with the
committed file. If the comparison fails, regenerate and commit the SVG.

```sh
dallow analyze . --badge build/dallow.svg --fail-on never
diff -u dallow.svg build/dallow.svg
```

- `--badge` writes a file alongside the usual report. The normal exit
  policy still applies, including exit `1` if findings reach the threshold.
  `--fail-on never` ignores severity. A [duplication limit](#limit-duplication)
  can still fail the run.
- The path is relative to the working directory. dallow creates missing
  directories and replaces an existing SVG at that path.
- Use `analyze` on one package per badge. For example, run
  `dallow analyze packages/app --badge docs/app.svg` from a monorepo root.
  Keep the `project-health` rule enabled and run `--recursive` and
  `--write-baseline` separately.
- The [package score](#health-score) honours inline suppressions.
  Changed-file filters and baselines only affect the report and exit code.

## Usage

Each command accepts a package path. Omit it to use the current directory.

```sh
dallow analyze               # Run all enabled checks and score the package
dallow init                  # Create a starter dallow.yaml
dallow config                # Print the effective settings and their source
dallow dead-code             # Find unreachable declarations and members
dallow deps                  # Check dependencies against pubspec.yaml
dallow circular              # Find cycles between files
dallow boundaries            # Check the import rules in dallow.yaml
dallow duplication           # Find repeated blocks of Dart code
dallow complexity            # Measure complexity and score it in isolation
```

### Preview and apply fixes

Run `dallow fix` on one package at a time. Review the diff before applying
the edits, especially for dependencies used by tools or assets.

```sh
dallow fix . --dry-run       # Print a diff without writing any files
dallow fix .                 # Apply the proposed changes
dart pub get                 # Use flutter pub get for Flutter projects
dart analyze
dart test
```

The command removes unused dependencies with simple, one-line version
constraints and unreferenced private functions, class methods and constants
on their own lines. It never deletes whole files. It respects `dallow.yaml`
and inline suppressions. It skips files with bare carriage returns and
preserves LF and CRLF line endings.

It keeps packages named in Flutter plugin declarations or in asset
literals that remain after the edits.
If linked Dart files, directories or configuration could hide imports,
dallow leaves the manifest untouched. Use `dependencies.ignore` to protect
other packages used outside Dart.

dallow keeps public declarations and those with annotations or embedded
comments. It skips generated files, libraries with parts or conditional
imports, and files with unresolved imports.
It checks proposed Dart edits in memory and skips a file if the change
would introduce a diagnostic. If the package changes during analysis,
rerun the command. Always review the resulting changes in version control.

### Options

Run `dallow <command> --help` for command-specific help. Flags take precedence
over `dallow.yaml`.

| Flag | Effect | Default |
| --- | --- | --- |
| `-f, --format` | Choose `console`, `json`, `markdown`, `sarif`, `github-annotations` or `codeclimate` | `console` |
| `--badge <file.svg>` | Save a [score badge](#score-badge) with `analyze` | Off |
| `-r, --recursive` | Check each [workspace package](#monorepos) | Off |
| `--workspace <name-or-glob>` | Select packages by name or relative path. Repeat to add patterns, prefix with `!` to exclude | All |
| `--changed-workspaces <ref>` | Check packages with files changed since a Git ref | All |
| `-c, --config <file>` | Use one settings file for all packages | `dallow.yaml` |
| `--fail-on` | Exit `1` at or above `error`, `warning` or `info`, or choose `never` | `error` |
| `--hotspots` | Rank files by [change frequency and complexity](#hotspots) with `complexity` | Off |
| `--since <date>` | Start of the hotspot window, using a Git date | 6 months ago |
| `--min-commits <count>` | Minimum commits per hotspot | 1 |
| `--top <count>` | Maximum number of hotspots | 10 |
| `--max-complexity` | Cyclomatic complexity limit (minimum 1) | 10 |
| `--max-cognitive` | Cognitive complexity limit (minimum 1) | 15 |
| `--min-block-size` | Minimum repeated block size in tokens (minimum 4) | 50 |
| `--min-lines` | Minimum number of lines each copy must span | 1 |
| `--threshold <percent>` | Exit `1` above this duplication percentage (0–100) | Off |
| `--max-cycle-size` | Skip cycles larger than this many files (minimum 2) | Unlimited |
| `--include-tests` | Check test directories for duplication | Off |
| `--include-generated` | Include [generated code](#generated-code) in findings and scores | Off |
| `--changed-since <ref>` | Keep changed files and package-wide findings | Off |
| `--baseline <file>` | Hide previously recorded findings | Off |
| `--write-baseline <file>` | Save current findings and exit `0` | Off |
| `--report-unused-ignores` | Report unused `dallow-ignore` comments | Off |
| `--allow-unresolved` | Warn about unresolved source and continue | Off |

### Hotspots

Use `complexity --hotspots` to see which complex files change most often.
The default report lists up to 10 files from the last six months.

```sh
dallow complexity . --hotspots
dallow complexity . --hotspots --since '90 days ago' --min-commits 3 --top 5 --format json
```

Each file's score is its commit count times the sum of its current
cyclomatic complexities, including functions below the warning threshold.
Ties sort by file path. The ranking uses the available Git history for
each current path, so fetch the full window in CI. It honours source
exclusions and workspace selection. Finding filters, the health score
and the exit threshold are independent of this ranking.

The console and Markdown reports include a Hotspots section. JSON adds a
`hotspots` array of objects with `file`, `commits`, `complexity` and `score`.
Use positive counts. Outside a Git work tree, dallow exits `64`.

### Reports

```sh
dallow analyze . --format json --fail-on never > dallow.json
dallow analyze . --format markdown --fail-on never > report.md
dallow analyze . --format sarif --fail-on never > dallow.sarif
```

Reports go to stdout. Diagnostics and progress go to stderr. JSON contains
a `summary` with counts by severity and a `findings` array. Each finding has
a `kind`, `severity` and `message`, plus `file`, `line` and `symbol` when
available. Paths are relative to the package. Recursive runs add `package`.

For the score, find the `project-health` entry and read its numeric `score`
and string `grade`. This [jq](https://jqlang.org/) command extracts both.

```sh
jq '.findings[] | select(.kind == "project-health") | {score, grade}' dallow.json
```

### SARIF output

Upload `dallow.sarif` to a code scanning service such as GitHub using
[upload-sarif](https://github.com/github/codeql-action/tree/main/upload-sarif).
The SARIF 2.1.0 report uses finding kinds as rule IDs and maps `info` to
`note`. Only findings with a file and line get source locations.

### GitHub Actions annotations

Add these steps after checkout and Dart setup. GitHub reads the
[workflow commands](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-commands)
directly from stdout. File findings carry their location, and package-wide
findings appear as notices, warnings or errors in the run.

```yaml
- run: dart pub get
- run: dart pub global activate dallow
- run: dart pub global run dallow:dallow analyze . --format github-annotations --fail-on warning
```

### GitLab Code Quality

Publish a [Code Quality report](https://docs.gitlab.com/ci/testing/code_quality/)
using GitLab's Code Climate JSON format. Each issue has a stable fingerprint.
Findings without a file use the package's `pubspec.yaml`. Missing lines
default to line 1. Run from the repository root and add `-r` for a workspace.

```yaml
quality:
  image: dart:stable
  script:
    - dart pub get
    - dart pub global activate dallow
    - dart pub global run dallow:dallow analyze . --format codeclimate --fail-on never > quality.json
  artifacts:
    reports:
      codequality: quality.json
```

### Exit codes

| Code | Meaning |
| --- | --- |
| `0` | The command completed and any gates passed |
| `1` | A check failed, duplication exceeded its limit or files changed during `fix` |
| `64` | Invalid command, path, configuration, Git ref or baseline, or a badge or config write failed |
| `69` | No Dart SDK found. Put `dart` on `PATH` or set `DART_SDK` to the SDK root |
| `70` | Unexpected analysis failure. See stderr for the path and error |
| `78` | A source file, internal import or export, or declared dependency couldn't be resolved |

For exit `70`, stderr contains a single diagnostic line. With `--format json`,
stdout contains an `error` object with `code`, `path` and `message` fields.
No findings are available, even with `--fail-on never`.

For exit `78`, run `dart pub get` or `flutter pub get`, check the reported
paths and regenerate missing files. With `--allow-unresolved`, incomplete
references can lead to incorrect dead-code and cycle reports.

## PR gate

To fail CI on warnings and errors anywhere in the package, run
`dallow analyze . --fail-on warning`. To introduce checks gradually, use a
changed-file filter, a baseline or both.

### GitHub Action

For a Dart package, add this workflow to `.github/workflows/dallow.yml`.

```yaml
name: Dallow
on: pull_request
permissions:
  contents: read
jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: LeeMatthewHiggins/dallow@main
```

Pin the action to a reviewed commit for reproducible builds. It checks out
the full history, sets up stable Dart, resolves dependencies and runs
`analyze . --fail-on warning`. The action’s `fail-on` input overrides
the package setting. On pull requests it compares with the base
commit. Other events check the full package.

On self-hosted runners, use Actions Runner 2.327.1 or later for
[the built-in checkout step](https://github.com/actions/checkout/blob/v7/README.md#whats-new).

Use `with:` to set `command`, `path`, `format`, `fail-on`, `changed-since` or
`recursive`. Set `changed-since: ''` to check the full package on a PR.
For a prepared Flutter checkout, run `flutter pub get` first and set
`checkout`, `setup-dart` and `pub-get` to `'false'`. Keep full Git history
for changed-file checks.

To upload results, set `format: sarif` and `upload-sarif: 'true'` and grant
the job `security-events: write`. The upload also runs when findings fail
the gate. See [all action inputs](action.yml).

### Check files changed on a branch

```sh
dallow analyze . --changed-since origin/main --fail-on warning
```

Make sure CI fetches the base ref and enough history to find its common
ancestor with `HEAD`. dallow uses `git diff origin/main...HEAD`, so it
includes existing findings in changed files. Package-wide findings and
those in `pubspec.yaml` always pass this filter.

### Limit duplication

To fail only when more than 3% of scanned tokens appear in repeated
blocks of at least 50 tokens and five lines, run

```sh
dallow duplication . --min-lines 5 --threshold 3 --fail-on never
```

`duplication` and `analyze` show the percentage in the console summary.
JSON includes `summary.duplicationPercent`, `duplicatedTokens` and
`scannedTokens`. Each copy must meet both minimums. Overlapping tokens
count once. Directives and excluded files contribute no tokens.

The gate compares the unrounded percentage before report filters, even
with `--fail-on never`. A recursive run uses the workspace root's limit
and combines token counts across packages. Copies are matched within
each package.

### Accept a known backlog

Capture the current findings once and commit the baseline.

```sh
dallow analyze . --write-baseline .dallow-baseline.json
```

In CI, fail on warnings or errors outside that baseline.

```sh
dallow analyze . --baseline .dallow-baseline.json --fail-on warning
```

dallow matches findings by package, kind, file, symbol and normalised
message. Older baselines without package paths still match across members.
Regenerate them with `-r` to distinguish identical findings in siblings.
Moving a declaration a few lines won't make the finding new. Refresh the
baseline as you fix issues. Writing a baseline records findings before
inline suppressions and ignores `--changed-since` and `--baseline`.
The saved health score honours suppressions so an unchanged project
matches its baseline on the next run.

### Inline suppression (`dallow-ignore`)

For a reviewed exception, add a comment on the finding's line or just above it.

```dart
// dallow-ignore: dead-code called from native code
void _onNativeEvent() {}
```

Use comma-separated [finding kinds](#finding-kinds) to suppress several.
A bare `// dallow-ignore` applies to all kinds on its line and the next.
Use `// dallow-ignore-file: circular-import` anywhere in the reported file
for a finding without a line. To cover a block, put
`// dallow-ignore-start: duplicate-code` above it and `// dallow-ignore-end`
below it. Only findings that start in the range match. Both forms accept
comma-separated kinds. Omit the colon and list to suppress all kinds.
An unmatched start or end suppresses nothing. Pass
`--report-unused-ignores` to find redundant comments.

## Configuration

```sh
dallow init                      # Create dallow.yaml in the current directory
dallow config                    # Inspect settings without running any checks
dallow config packages/app --config ci.yaml --max-cognitive 12
```

`dallow init [path]` writes a commented starter with the default settings.
It exits `64` if the file already exists. `dallow config [path]` prints
YAML with the source file and any flags that override it. It uses the
same settings as a check, including [workspace defaults](#monorepos).

Every key is optional. Keep only the settings your team needs. Unknown
keys, invalid values and malformed globs cause exit `64`.

```yaml
exclude:
  - lib/legacy/**
  - "*_legacy.dart"
entry: [lib/src/hooks/**]
dead-code:
  used-annotations: [RoutePage, injectable]
generated:
  report: false
  patterns: ["*.gql.dart"]
fail-on: warning
rules:
  dead-code: error
  circular-import: off
overrides:
  - files: [lib/src/experimental/**]
    rules: {dead-code: warning}
dependencies:
  ignore: [build_runner]
circular:
  max-cycle-size: 20
duplication:
  min-block-size: 50
  min-lines: 5
  threshold: 3.5
  include-tests: false
  exclude: [lib/data/**]
complexity:
  max-complexity: 15
  max-cognitive: 20
```

- A blank `exclude`, `generated.patterns`, `dependencies.ignore` or
  `duplication.exclude` is an empty list. Use `[]` for an empty `entry` list.
- `exclude` hides findings in matching Dart files. References and imports
  in those files still count. Use `duplication.exclude` to skip only the
  duplication check.
- Globs support `*`, `**`, `?`, `[abc]` and `{a,b}`. A pattern containing
  `/` matches a path relative to the package root. Other patterns match
  filenames at any depth.
- `rules` accepts `error`, `warning`, `info` or `off` for each finding kind
  except `unused-ignore`, which has its own flag. See how rule settings
  affect the [health score](#health-score).
- Use `entry` for files loaded by a framework or another external caller.
  dallow keeps their declarations, members and the code they call.
- Use `dead-code.used-annotations` to keep declarations found by a code
  generator or reflection. List names without `@` or import prefixes.
  For example, `RoutePage` matches `@RoutePage()` and `injectable` matches
  `@di.injectable`. An annotated type keeps all its members. Annotating
  one member keeps that member and its type. A constructor or enum
  constant can also carry the annotation.
- Each `overrides` item needs `files` globs and a `rules` map. For each
  kind, the last matching rule wins over the package setting. The example
  above lowers dead-code errors to warnings in the experimental directory.
  Findings without a file, such as `project-health`, use the package setting.

### Architecture boundaries

Use `boundaries` to restrict imports and exports within a package.
`dallow analyze` includes this check when configured. Run
`dallow boundaries` to check only the architecture.

Choose a preset if your directories follow one of these layouts.

```yaml
boundaries:
  preset: layered
```

- **`layered`** expects `lib/presentation/`, `lib/application/`,
  `lib/domain/` and `lib/data/`. Presentation can import application.
  Application and data can import domain. Domain stands alone.
- **`feature-first`** expects `lib/features/<name>/` and `lib/shared/`.
  Each feature can import its own files, shared code and another feature's
  public files. Its `src/` directory is private to that feature. Shared code
  cannot depend on features.

For other layouts, define named zones and list the other zones each can
import. The first matching zone wins. Files in the same zone can always
import each other. An omitted or empty list allows only same-zone imports.

```yaml
boundaries:
  zones:
    ui: [lib/screens/**, lib/widgets/**]
    core: [lib/core/**]
  rules:
    ui: [core]
    core: []
```

dallow checks direct imports and exports, including conditional targets.
It flags a forbidden dependency on the directive's line and reports each
unmatched file once. Generated and excluded files still count as import
targets, even when findings inside them are hidden. External packages and
SDK imports are outside these rules.

To skip only the boundary check in tests and tools, use an override.

```yaml
overrides:
  - files: [test/**, bin/**, tool/**]
    rules: {boundary-violation: off}
```

### Generated code

By default, dallow skips generated code when reporting dead code, cycles,
duplication and complexity. Generated files still contribute references
and dependency usage. To include their findings and complexity in the
score, pass `--include-generated` or set `generated.report: true`.

dallow recognises common filenames such as `*.g.dart`, `*.freezed.dart`,
`*.gr.dart`, `*.gen.dart`, `*.mocks.dart` and protobuf outputs. It also
checks generated-file banners and detects `flutter gen-l10n` output using
`l10n.yaml` or Flutter's defaults. Add project-specific patterns under
`generated.patterns`.

### Monorepos

```sh
dallow analyze -r . --fail-on warning
```

dallow looks for `melos.yaml` package globs first, then a pub workspace's
`workspace:` list, then nested `pubspec.yaml` files. Melos patterns support
`*`, `**`, `?` and `{a,b}`. Unsupported patterns cause exit `64`.

Inline suppressions and unused comments are matched within each member.
Identical filenames in sibling packages cannot suppress one another.

Each package gets its own report entries and score. It uses its own
`dallow.yaml` if present, falling back to the workspace file. This also
works when checking a declared pub or melos member directly. Use
`--config` to apply one file to every member.

If CI checks a member directly, run `dallow config path/to/member` after
upgrading. A member without its own file now inherits the workspace gate.
For example, with `fail-on: info` at the root, a warning that previously
passed now exits `1`. Use `--fail-on error` to keep the previous default.

Run `dallow config -r .` to print a YAML document per package. The root
sets `fail-on` and `duplication.threshold` for the combined run. The
workspace selectors below also work with `config`.

In a recursive run, dallow follows references between selected workspace
members, including calls from a sibling's tests, conditional imports and
inherited members of re-exported classes.
Run `pub get` first so those imports resolve to the local packages.
A single-package run sees only that package's callers.

#### Select packages

Use `--workspace` to match a package's `name` in `pubspec.yaml` or its path
from the workspace root. Quote globs to keep the shell from expanding them.
A member can match any include pattern. Exclusions always win.

```sh
dallow analyze . --workspace core --workspace 'apps/*' --workspace '!apps/demo'
dallow analyze . --changed-workspaces origin/main --fail-on warning
```

Both options imply `--recursive` and work together. If the `--workspace`
patterns match no packages, dallow lists the available names and paths
and exits `64`.

Run `dallow dead-code -r` without filters before deleting a symbol, since an
unselected package may use it.

`--changed-workspaces` selects whole packages before analysis using
`<ref>...HEAD`. A changed or deleted file counts for the closest enclosing
member. A change to `dallow.yaml`, `analysis_options.yaml` or `pubspec.yaml`
at the root counts for every selected member. If no selected member
changed, dallow reports that on stderr and exits `0`.

Add `--changed-since <ref>` to filter findings inside the selected packages
or `--baseline <file>` to hide existing findings. `--write-baseline` replaces
the file with results from the selected packages only. If
`--changed-workspaces` finds no changed members, dallow leaves the file
untouched.

## What it checks

### What counts as used

dallow uses the Dart analyzer to resolve references. It follows them from
the public API and from code outside `lib/`, including `bin/`, `test/` and
`example/`. Unreachable private declarations and `lib/src/` internals are
candidates for removal. A field that is only written can still be unused.

If a file has no reachable declarations, dallow reports one `unused-file`
warning at the first declaration. A file with any live declaration keeps
individual `dead-code` findings. Callers may still need a library with
exports, unnamed extensions or a live `part`. Those libraries keep
individual findings, as do libraries with parts the analyzer skipped.
Configure `unused-file` and `dead-code` separately under `rules`.

The check accounts for exports, inherited public members, overrides,
operators, `call()`, object-pattern getters, conditional imports and
exports, unnamed extensions and references from generated code. It also
keeps VM entrypoints marked with `@pragma('vm:entry-point')`, their
members and fields of FFI `Struct` and `Union` types.

### Dependencies, cycles and duplication

- The **dependency check** compares imports and exports, including conditional
  alternatives, with `pubspec.yaml`. Dependencies used only in tests, examples
  or tools usually belong in `dev_dependencies`. dallow recognises common
  generators, lint rules and federated plugin implementations. List other
  packages used without imports under `dependencies.ignore`.
- **Circular imports** are groups of files that reach one another through imports
  or exports. Check barrel files when a group is large.
- **Duplication** compares token sequences, ignoring directives and
  normalising identifiers and literals. Renaming variables still produces
  a match. Each finding lists every copy in file and line order, including
  copies in other files. Use `--include-tests` to scan `test/`,
  `integration_test/` and `test_driver/` for repeated blocks.

### Complexity

`dallow complexity . --max-complexity 10 --max-cognitive 15` reports
functions that exceed either limit. Each finding names the exceeded
metric and shows both values. Reaching twice either limit is an error.

Cyclomatic complexity counts paths through the code. Cognitive complexity
measures how many decisions you have to keep in mind at once. It starts
at zero. Branches, loops, catches and switches cost one point plus their
nesting depth. A switch costs the same regardless of its case count.
An `else` or `else if` adds one point, including in collection literals.
For branches and loops, nesting increases inside the body. Conditions
stay at the outer depth. Each run of `&&` or `||` costs one, so
`a && b && c` costs one and `a && b || c` costs two.

Three nested `if` statements cost six cognitive points (1 + 2 + 3).
Three independent checks with early returns cost three. Closures are
measured separately. Cognitive complexity affects the CI gate, while the
[health score](#health-score) keeps its original cyclomatic calculation.

### Finding kinds

Use these IDs in `rules`, inline comments and scripts.

| Kind | Default severity | Meaning |
| --- | --- | --- |
| `dead-code` | Warning | An unreachable declaration or member |
| `unparseable-pubspec` | Error | Invalid `pubspec.yaml`, including invalid UTF-8. dallow skips this package and continues with the others |
| `unused-file` | Warning | No declaration in the file is reachable |
| `unused-dependency` | Warning | A regular dependency with no detected use |
| `unused-dev-dependency` | Warning | A dev dependency with no detected use |
| `test-only-dependency` | Warning | A regular dependency used only outside `lib/`, `bin/`, `hook/` and `web/` |
| `missing-dependency` | Error | An imported package absent from the manifest |
| `misplaced-dependency` | Warning | A dev dependency used under `lib/` |
| `circular-import` | Warning | A group of files that import or export one another |
| `boundary-violation` | Warning | A forbidden dependency or a file outside every [zone](#architecture-boundaries) |
| `duplicate-code` | Warning | A repeated token block |
| `high-complexity` | Warning or error | A function above either complexity limit |
| `project-health` | Info | The package score and grade |
| `unresolved-source` | Warning | A resolution problem with `--allow-unresolved` |
| `unused-ignore` | Info | A redundant suppression with `--report-unused-ignores` |

## Health score

`dallow analyze` starts each package at 100 and subtracts two penalties.
Grades are A (90–100), B (80–89), C (70–79), D (60–69) and F (0–59).
Use the same settings over time to track a project's progress. A single
finding can move the score considerably in a small package.

An inline `dallow-ignore` removes the matching finding from the score,
including a complexity penalty. The function still counts towards package
size. Baselines and `--changed-since` filter the report after scoring, so
the badge still reflects the whole package.

**Cyclomatic complexity costs up to 60 points.** Each function, method, constructor
or closure starts at 1. Branches, loops, switch cases, catch clauses and
the operators `&&`, `||`, `?:` and `??` add to its complexity. A body over
the limit counts once. At twice the limit or more it counts twice and
defaults to an error. Hiding `high-complexity` findings doesn't change the
measurements.

**Other findings cost up to 40 points.** An error weighs 2, a warning 1
and an info finding 0.25. A duplicated block gets an additional multiplier
of `blockTokens / minBlockSize`. These weights use configured rule levels.
Disabled rules contribute no findings to this penalty. Resolution warnings
and unused suppressions don't count.

```text
functions = max(1, declared functions + methods + constructors)
complexityPenalty = min(60, round(400 * weightedOverLimit / functions))
findingsPenalty   = min(40, round(100 * weightedFindings / functions))
score = 100 - complexityPenalty - findingsPenalty
```

Closures can exceed the limit but don't increase the denominator. For
example, in a package of 100 declared functions, one function just over
the limit costs 4 points and one dead-code warning costs 1. The result
is **95/100 (A)**. The `complexity` command applies only the first penalty, so
it would report **96/100 (A)**.

The health message also shows the total size of reported duplicate blocks
(counting each group once), the number of dead symbols
(including top-level declarations grouped by file) and the highest
measured complexity, even when a penalty rounds to zero. The peak includes
suppressed functions. JSON exposes these counts and both penalties under
`inputs` on the `project-health` finding. Both outputs omit counts for
checks that did not run, including dead code and duplication when using
`dallow complexity`.

## Use as a library

Add `dallow` to your project with `dart pub add --dev dallow`. To generate
the same SVG from Dart, pass a finding's `ProjectHealth` to
`renderHealthBadge`.

```dart
import 'dart:io';

import 'package:dallow/dallow.dart';

Future<void> main() async {
  final findings = await analyze('.');
  for (final finding in findings) {
    if (finding.health case final health?) {
      await File('dallow.svg').writeAsString(renderHealthBadge(health));
    }
  }
}
```

Use `analyzeWorkspace` for multiple packages. Both functions accept
`checks:` and `config:`. Pass `ignores: IgnoreMode.raw` to include
suppressed findings in both the report and the score.
See [example.dart](example/example.dart) for reporting and exit codes.

## Contributing

Run the same checks as [CI](https://github.com/LeeMatthewHiggins/dallow/blob/main/.github/workflows/ci.yml)
in a checkout.

```sh
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
dart run bin/dallow.dart analyze . --fail-on warning --badge doc/dallow.svg
dart pub publish --dry-run
```

Commit any badge change before the publish dry run, which checks for a
clean working tree. [Report issues and propose changes on GitHub](https://github.com/LeeMatthewHiggins/dallow/issues).

### Reference runs

The release workflow reruns dallow on
[five open-source projects](doc/open-source-runs.md) for each `v*` tag.
To refresh the pages locally, put Flutter on `PATH` and run
`dart run tool/reference_runs.dart --work-dir /tmp/dallow-reference`.
The [project list](https://github.com/LeeMatthewHiggins/dallow/blob/main/tool/reference_runs/projects.yaml)
pins the revisions. Use `--only <slug> --output <directory>` to try one
project in a separate output directory.

dallow draws on [fallow](https://github.com/fallow-rs/fallow) for TypeScript
and JavaScript. See the [feature comparison and roadmap](doc/fallow-parity.md),
[agent instructions](AGENTS.md) and [dallow skill](skills/dallow/SKILL.md).

## License

[MIT](LICENSE)
