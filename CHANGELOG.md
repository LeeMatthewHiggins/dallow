# Changelog

## Unreleased

- Invalid baseline context fields now report the offending field and exit
  with code `64`. Missing and null context fields remain valid.
- Inline `dallow-ignore` comments remove matching findings and complexity
  penalties from the health score and badge. Baselines and changed-file
  filters still leave the score intact.

### Breaking

- `analyze` and `analyzeWorkspace` now default to `IgnoreMode.apply`.
  Pass `ignores: IgnoreMode.raw` to retain the previous unfiltered results.

## 0.5.0 - 2026-12-28

- `dallow analyze . --badge dallow.svg` writes a shareable SVG with the
  package's health score and grade. The badge uses the full package score
  even when a baseline, inline comment or Git diff filters the report.
- JSON `project-health` findings include a numeric `score` and a string
  `grade`. The scoring formula is unchanged.
- Dart callers can read `Finding.health` and pass its `ProjectHealth` value
  to `renderHealthBadge` to generate an SVG without running the CLI.
- The package now declares Dart 3.11 as its minimum SDK, matching the
  existing `analyzer` dependency.
- Updated the installation guide, examples and agent instructions. Added
  a CI check that verifies the README badge against the current score.

## 0.4.0 - 2026-11-24

### Breaking

- Duplication's default minimum block is `50` tokens, up from `20`. Pass
  `--min-block-size 20` to restore the old threshold.
- Duplication skips test code (`test/`, `integration_test/`, `test_driver/`)
  unless `--include-tests` or `duplication.include-tests: true` is set.
- The health score is measured against declared functions, so closures no
  longer dilute it: 4 points per percent of functions over the complexity
  limit, and 1 point per weighted finding per hundred functions. Scores are
  lower than in 0.3.0 for the same code.
- Library: `analyze` and `analyzeWorkspace` run every check by default,
  including complexity, as the `dallow analyze` command does. `SarifReporter`
  no longer implements `Reporter`; `Reporter(ReportFormat.sarif)` is
  unchanged.
- A package whose own source cannot be resolved is refused with exit `78`.
  `--allow-unresolved` analyses it anyway and reports each gap as an
  `unresolved-source` warning (#23).

### Added

- `dallow.yaml` configuration: `exclude` globs, `fail-on`, per-kind `rules`,
  `dependencies.ignore`, `circular.max-cycle-size`, `duplication.*` and
  `complexity.max-complexity`. `--config <file>` names another file. A
  recursive run falls back from each package to the workspace root. Unknown
  keys, wrong types and invalid globs exit `64`.
- Generated code (`*.g.dart`, `*.freezed.dart`, `*.gr.dart`, `*.mocks.dart`,
  `*.gen.dart`, protobuf outputs, and files with a generated-code banner) is
  left out of the findings and the health score while still feeding the symbol
  graph. `flutter gen-l10n` output is recognised from `l10n.yaml` or the
  tool's defaults. `--include-generated` reports it.
- The health message carries a letter grade (A–F) and the number of functions
  over the complexity limit.
- `dallow --version` prints the dallow and `analyzer` versions.
- Library: `analyze` and `analyzeWorkspace` take `config:`, `reportGenerated:`
  and `duplicationIncludesTests:`, and accept a relative path.
  `DallowConfig`, `RuleLevel`, `ConfigException` and `SourceScope` are
  exported.
- `doc/open-source-runs.md` reports results on five open-source projects, and
  `doc/fallow-parity.md` compares dallow with fallow.

### Fixed

Dead code no longer reports:

- members of a generic class or extension reached through an instantiated
  type;
- fields read only through `++`, `+=` or `??=`, and setters or `[]=`
  operators invoked only by assignment;
- operators, `call()` methods and getters read through an object pattern;
- public members inherited by an exported type from an unexported supertype;
- symbols referenced only from an unnamed extension;
- constants used only as an annotation on a field or top-level variable;
- fields of a `dart:ffi` `Struct` or `Union`;
- getters whose setter is in use;
- symbols annotated `@pragma('vm:entry-point')`;
- the alternates of a conditional import or export, including extension
  members (#24).

Other fixes:

- Dependencies: imports are read from parsed directives, so an `import` line
  inside a string literal is no longer reported as a missing dependency.
  `build_config` and `sky_engine` are not reported unused.
- Duplication: directives are excluded, so files that share an import header
  no longer match each other (#15).
- Health score: a duplicated block weighs `tokens / minBlockSize` (#25).
- `--changed-since` returned an empty change set when the package path
  contained a symbolic link.
- `analyze` completes on Dart 3.10 dot shorthands in constant contexts.

### Performance

- Duplication is about 40 times faster on large packages, with identical
  findings.

## 0.3.0 - 2026-06-28

- Dependencies: upgrade `analyzer` from `^7.0.0` to `^14.0.0`. This migrates the
  symbol graph and dead-code check off the legacy element model onto analyzer's
  unified `Element`/`Fragment` API: source locations and the synthetic-property
  distinction now come from fragments (`firstFragment`, `isOriginDeclaration`),
  declaration nodes are resolved via `declaredFragment` rather than
  `declaredElement`, and `ClassDeclaration`/`EnumDeclaration` names are read from
  their `namePart`. Behaviour is unchanged — all checks produce identical
  findings. No CLI or output changes.

## 0.2.1 - 2026-06-25

- Packaging: add an `example/` (CLI usage walkthrough) and a `.pubignore` that
  drops the `test/` and `tool/` trees from the published archive — the test
  fixtures deliberately import undeclared packages to exercise the deps check,
  which pub flagged as packaging warnings.
- Metadata: broaden the package description to name the duplication and
  complexity checks, add pub.dev `topics`, and declare `issue_tracker`.

## 0.2.0 - 2026-06-25

- Complexity: added a resolved-AST cyclomatic-complexity check for functions,
  methods, constructors, and closures, plus a `complexity` subcommand and
  `--max-complexity` threshold. Findings above the threshold are warnings;
  findings at least twice the threshold are errors.
- Health score: `analyze`/`complexity` now emit an info-level project-health
  finding with a deterministic 0–100 score derived from complexity excess and
  non-complexity finding density.
- PR gate: inline `dallow-ignore` suppression. A `// dallow-ignore` comment on a
  finding's line — or the line directly above it — removes that finding before
  the gate, so it neither prints nor affects the exit code. Scope it to one
  check with `// dallow-ignore: <check-kind>` (a comma-separated list, plus an
  optional trailing reason). Comments are read from the analyzer's token stream
  rather than by scanning text, and suppression composes with `--changed-since`
  and `--baseline` (applied first, against the raw findings).
  `--report-unused-ignores` surfaces stale directives that matched nothing as
  info-level `unused-ignore` findings.
- SARIF output: `--format sarif` emits a SARIF 2.1.0 log for code-scanning
  platforms (e.g. GitHub Advanced Security). The single `run` advertises one
  rule per check kind (`tool.driver.rules`, with a `shortDescription` and a
  `defaultConfiguration.level` mapped from severity — `error`/`warning`/`note`),
  and one `result` per finding (`ruleId` = check kind, mapped `level`, message,
  and a `physicalLocation` with a relative POSIX URI + `region.startLine` only
  when the finding has both a file and a line). Whole-package and
  `pubspec.yaml`-level findings (a file but no line) are emitted as valid
  results without a `physicalLocation`, since GitHub code-scanning needs
  `region.startLine` and would otherwise pin a region-less location to line 1.
  Wired through `--format` on every subcommand.
- PR gate: `--changed-since <ref>` filters findings to files changed since a
  git ref (merge-base `<ref>...HEAD`); whole-package and `pubspec.yaml`
  findings are always kept, and a non-git tree or bad ref exits `64` with a
  clear message instead of crashing.
- PR gate: `--baseline <file>` suppresses findings recorded in a JSON baseline,
  and `--write-baseline <file>` captures the current findings as one (exit `0`),
  so a team can adopt the gate on a dirty codebase and fail only on *new*
  findings. Baseline entries are matched by a line-independent fingerprint
  (kind + file + symbol + normalised message), so they survive line shifts. The
  filters compose and apply to every subcommand.
- Duplication: added a token-level duplicate-code check, `duplication`
  subcommand, `analyze` wiring, and `--min-block-size` threshold.
- Dead code: now reports **unused class members** (methods, getters/setters,
  fields), not just top-level symbols, on the resolved element graph. A member
  is flagged when it is private (or belongs to a non-public-API `lib/src`
  class) and unreachable from any entrypoint. Members reached through
  inheritance — an `@override`, an interface implementation, or a member
  overridden by a subtype — are kept (they may be dispatched dynamically), as
  are public members of public-API classes and fields initialised through a
  `this.x` constructor parameter. Member findings carry a qualified
  `EnclosingType.member` symbol.
- Monorepos: new `-r, --recursive` flag on `analyze` (and every sub-command)
  discovers and analyses all member packages in one run, instead of the
  single-package default. Packages are found from a `melos.yaml` `packages:`
  globs list (honouring `ignore:`), a pub-workspace `workspace:` member list,
  or, failing both, every nested `pubspec.yaml`; build/tooling/symlink dirs are
  skipped. Findings are attributed to their package (console/markdown prefix,
  JSON `package` field) and `--fail-on` is evaluated across all packages.
- Dead code: register Dart 3 `extension type` declarations, so a dead one is
  flagged (labelled "extension type") instead of silently skipped.
- Circular imports: `--max-cycle-size` now rejects values below the smallest
  possible cycle (2) with a usage error, instead of silently disabling the
  check.
- Docs: README exit-codes section now documents `64` (usage) and `69` (no SDK)
  alongside `0`/`1`.
- Build: `tool/build.sh` aborts loudly if no platform binary was produced,
  rather than packaging a binary-less zip.

- Deps: federated plugin implementations (`<base>_web`, `<base>_android`,
  `<base>_platform_interface`, …) are no longer flagged as unused when their
  base plugin is a declared dependency.
- Circular imports: long cycle membership is truncated in the message with an
  "(+N more)" suffix, and a new `--max-cycle-size` flag skips cycles above a
  given size (e.g. a known barrel mega-cycle) while still catching small ones.
- Dead code: skip synthetic elements at registration, so an explicit getter's
  synthetic backing variable is no longer reported as a phantom dead symbol.

- Dead code: seed each public library's export namespace as a reachability
  root, so `lib/src/` symbols surfaced through a barrel re-export are no longer
  false-flagged.
- Dead code: track references made inside `typedef` declarations; symbols used
  only through a typedef are no longer false-flagged.
- Dead code: derive the symbol-kind label from the resolved element type rather
  than `runtimeType.toString()`.
- Deps: anchor the `package:` scan to `import`/`export` directive lines so
  mentions in comments or strings no longer count as usage.
- Circular imports: reworded to "Dependency cycle among N files" (the graph
  includes export edges; members are listed, not a traversal path).
- Extracted the exit-code gate into `exitCodeFor` for direct testing.
- Tests: re-export and typedef regressions, misplaced-dependency, reporters,
  and exit-code gating.

## 0.1.0

Initial release.

- `dead-code`: reachability-based dead-code detection over the resolved
  `analyzer` element graph.
- `deps`: dependency hygiene against `pubspec.yaml` (unused, missing, and
  misplaced dependencies).
- `circular`: import-cycle detection via strongly-connected components.
- `analyze`: runs every check.
- `console`, `json`, and `markdown` output formats with `--fail-on` exit-code
  gating.
