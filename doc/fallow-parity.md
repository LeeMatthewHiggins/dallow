# How dallow compares with fallow

This page compares dallow 0.5.0 for Dart and Flutter with
[fallow](https://github.com/fallow-rs/fallow) 3.45.0 for TypeScript and
JavaScript. The fallow comparison uses its README and
[documentation](https://fallow.tools/docs/) for that release.

**Yes** means dallow has an equivalent feature. **Partial** means some
capabilities are missing. **No** means the feature is unavailable in dallow.

## Summary

| Area | Parity | Biggest gap |
| --- | --- | --- |
| Dead code | Partial | No unused-file kind, no per-kind filters |
| Generated code and entrypoints | Partial | Annotation-driven entrypoints beyond `vm:entry-point` |
| Dependency hygiene | Partial | No check for unlisted binaries |
| Circular imports | Partial | No package-level cycles in a workspace |
| Duplication | Partial | One normalisation mode, no percentage gate |
| Configuration file | Partial | No `extends`, no per-path overrides, no `init` |
| Complexity and health | Partial | No cognitive complexity, churn analysis or minimum score gate |
| PR gate | Partial | No regression gate, no staged or diff-file input |
| Suppression | Partial | Line, file and range comments. No inventory command |
| Output formats | Partial | No compact or PR-comment formats |
| Monorepos | Partial | One graph per package |
| Auto-fix | No | |
| Architecture boundaries | No | |
| Editor, agent and CI integrations | Partial | No editor plugin or dedicated CI action |
| Inspection commands | No | No `list`, `explain`, `trace` or `inspect` |

## Where dallow is ahead

- **Resolved analysis by default.** dallow uses the Dart analyzer's resolved
  element model for reachability, cycles and complexity. fallow's default
  analysis is syntactic, with a TypeScript checker available through
  `--type-aware`.
- **Member-level dead code as standard.** Unused methods, getters, setters and
  fields are reported with inheritance and dynamic dispatch accounted for.
  fallow removes an unused class member only after type-aware analysis.
- **Unresolved source.** dallow exits `78` when it cannot resolve a source
  file or a required import or export. Use `--allow-unresolved` to continue.
  fallow reports `unresolved-import` as a finding and carries on.

## Checks

### Dead code

| fallow | dallow | Status |
| --- | --- | --- |
| `unused-export`, `unused-type` | `dead-code` for unreachable top-level symbols | Yes |
| `unused-class-member`, `unused-enum-member` | `dead-code` for class members, no per-value enum tracking | Partial |
| `unused-file` | A dead file shows up as one finding per symbol | No |
| `unresolved-import` | `unresolved-source`, or exit `78` | Yes |
| `duplicate-export` | None | No |
| `private-type-leak`, `deprecated-export-in-use` (opt-in) | None | No |
| Per-kind filter flags (`--unused-files`, `--unused-exports`) | Every dead symbol shares one kind | No |
| `--include-entry-exports`, `publicPackages` | Public API is always treated as an entrypoint | No |
| `--production` mode | `test/` and `example/` are always entrypoints | No |
| Component, store, server-action and Svelte findings | Not applicable to Dart | — |

The Dart counterpart of fallow's framework plugins is awareness of generated
code and of entrypoints declared by annotation. dallow leaves findings in
generated files (`*.g.dart`, `*.freezed.dart`, `gen-l10n` output,
banner-marked files, …) out of the report while still resolving them into the
graph. It treats `@pragma('vm:entry-point')` as an entrypoint. It has no
plugin mechanism to recognise other annotation-driven entrypoints such as
routes or dependency-injection registrations before code generation.

### Dependencies

| fallow | dallow | Status |
| --- | --- | --- |
| `unused-dependency` | `unused-dependency` | Yes |
| `unlisted-dependency` | `missing-dependency` | Yes |
| `dev-dependency-in-production` | `misplaced-dependency` | Yes |
| `unused-dev-dependency` | `unused-dev-dependency` | Yes |
| `test-only-dependency` | `test-only-dependency` | Yes |
| `unlisted-binary` | No check for `executables:` | No |
| `ignoreDependencies` config | `dependencies.ignore` | Yes |
| pnpm catalog and override rules, `type-only-dependency` | Not applicable to Dart | — |

A pub workspace equivalent worth considering is drift between member packages
that pin different constraints for the same dependency.

### Architecture

| fallow | dallow | Status |
| --- | --- | --- |
| `circular-dependency` | `circular-import` | Yes |
| `re-export-cycle` | Import and export cycles share one finding kind | Partial |
| `package-cycle` | None | No |
| `circularDependencies.allow` | `--max-cycle-size` | Partial |
| `boundary-violation`, zones, rules, four presets | None | No |
| `fallow guard`, rule packs, `policy-violation` | None | No |

### Duplication

| fallow | dallow | Status |
| --- | --- | --- |
| `code-duplication` | `duplicate-code` | Yes |
| Modes `strict`, `mild`, `weak`, `semantic` | One mode, equal to `semantic` (identifiers and literals normalised) | Partial |
| `--min-tokens` (default 50) | `--min-block-size` (default 50) | Yes |
| `--min-lines` (5), `--min-occurrences` (2) | None | No |
| `--threshold <pct>` duplication-percentage gate | None | No |
| `--near` near-miss clones | None | No |
| `--skip-local` cross-directory only | None | No |
| Imports ignored by default | Directives are skipped | Yes |
| Tests, mocks and build output ignored by default | Use `--include-tests` for tests and `--include-generated` for generated code | Yes |
| Stable `dup:<hash>` handles, clone families, extract suggestions | A fingerprint is used by the baseline only | No |

See [reference runs](open-source-runs.md) for duplication counts on Dart
and Flutter projects with the default settings.

### Complexity and health

| fallow | dallow | Status |
| --- | --- | --- |
| Cyclomatic complexity, `--max-cyclomatic` (default 20) | `--max-complexity` (default 10) | Yes |
| Cognitive complexity, `--max-cognitive` | None | No |
| CRAP score, coverage input (`--coverage`) | None | No |
| `long-file`, unit-size limit | None | No |
| Health score 0–100 with letter grade | [Score and grade](../README.md#health-score) based on complexity and finding density | Partial |
| Maintainability index, per-file scores | None | No |
| Hotspots from git churn, change coupling | None | No |
| Refactoring targets | None | No |
| Ownership and bus factor | None | No |
| Snapshots and trend (`--save-snapshot`, `--trend`) | None | No |
| `--min-score` gate | Gates use finding severity | No |
| SVG badge | [`dallow analyze . --badge dallow.svg`](../README.md#score-badge) shows one package's score and grade | Yes |
| CSS analytics, runtime coverage, mutation testing | Not planned | — |

## Workflow

### Gating and baselines

| fallow | dallow | Status |
| --- | --- | --- |
| `--changed-since <ref>` | `--changed-since <ref>` | Yes |
| `--baseline`, `--save-baseline` | `--baseline`, `--write-baseline` | Yes |
| `--fail-on-issues`, `--ci` | `--fail-on <severity>` | Yes |
| `--diff-file`, `--diff-stdin`, `--staged` | None | No |
| Line-level "new only" gating (`audit --gate new-only`) | File-level only | Partial |
| `--fail-on-regression`, `--tolerance`, regression baselines | None | No |
| `--baseline-mode count`, stale-baseline and growth gates, `baselines prune` | Identity matching only | Partial |
| Rule severities in config (`error`, `warn`, `off`) | `rules:` in `dallow.yaml` (`error`, `warning`, `info`, `off`) | Yes |
| Exit codes `0`, `1`, `2` | `0`, `1`, `64`, `69`, `70`, `78` | Different by design |

### Suppression

| fallow | dallow | Status |
| --- | --- | --- |
| `// fallow-ignore-next-line [kinds]` | `// dallow-ignore[: kinds]` on the line or the line above | Yes |
| `// fallow-ignore-file [kinds]` | `// dallow-ignore-file[: kinds]` | Yes |
| `fallow-ignore-start` / `-end` ranges for duplication | `dallow-ignore-start` / `-end` | Yes |
| `stale-suppression` (on by default) | `unused-ignore` behind `--report-unused-ignores` | Yes |
| `missing-suppression-reason` (opt-in) | Reason text is accepted, never required | Partial |
| `@public`, `@internal`, `@expected-unused` doc tags | No equivalent doc tags | No |
| `fallow suppressions` inventory | None | No |

### Output

| fallow | dallow | Status |
| --- | --- | --- |
| `human`, `json`, `markdown`, `sarif` | `console`, `json`, `markdown`, `sarif` | Yes |
| `compact` | None | No |
| `codeclimate` for GitLab Code Quality | `--format codeclimate` | Yes |
| `github-annotations` | `--format github-annotations` | Yes |
| `github-summary`, PR and MR comment formats | None | No |
| `badge` | `analyze --badge <file.svg>` writes the badge alongside the normal report | Yes |
| `--output-file`, `--quiet`, `--summary`, `--group-by` | Redirect stdout to save the report | No |
| Stable `finding_id`, `actions[]` and `next_steps` in JSON | Stable kind IDs, severity, message and optional location fields. Health findings include `score` and `grade` | Partial |
| Published JSON output schema | None | No |

### Monorepos

| fallow | dallow | Status |
| --- | --- | --- |
| Workspace discovery (npm, pnpm, Yarn, Bun, Deno) | melos, pub workspaces, nested pubspecs via `-r` | Yes |
| One module graph across all packages | One graph per package | Partial |
| `--workspace <name or glob>` | `--workspace` with repeatable include and exclude patterns | Yes |
| `--changed-workspaces <ref>` | `--changed-workspaces <ref>` | Yes |
| `--group-by package` | Findings carry a `package` field | Yes |
| Per-package config and baselines | Per-package `dallow.yaml` with a workspace-root fallback and one shared baseline per run | Partial |
| `fallow workspaces` diagnostics | The strategy and package count go to stderr | Partial |

### Configuration

fallow reads `.fallowrc.json`, `.fallowrc.jsonc`, `fallow.toml` or
`.fallow.toml`, with `extends`, per-rule severities, per-path `overrides`,
`entry` and `ignorePatterns`, ignore lists for dependencies and exports, and
sections for duplication, health and boundaries. `fallow init` writes a
starter file and `fallow config` prints the resolved result.

dallow reads a `dallow.yaml` at the package root (or the file named by
`--config`), falling back to the workspace root in a recursive run.

| fallow | dallow | Status |
| --- | --- | --- |
| `ignorePatterns` | `exclude` | Yes |
| `rules` | `rules` | Yes |
| `ignoreDependencies` | `dependencies.ignore` | Yes |
| `duplicates.minTokens`, `duplicates.ignore`, `duplicates.ignoreDefaults` | `duplication.min-block-size`, `duplication.exclude`, `duplication.include-tests` | Yes |
| `health.maxCyclomatic` | `complexity.max-complexity` | Yes |
| Unknown keys are a hard error | Unknown keys exit `64` | Yes |
| `entry`, `dynamicallyLoaded` | Inferred entrypoints and `vm:entry-point` only | No |
| `overrides[] {files, rules}` | None | No |
| `extends` | None | No |
| `ignoreExports`, `ignoreFindings` | `dallow-ignore` comments and baselines only | No |
| `FALLOW_*` environment variables | None | No |
| `fallow init`, `fallow config`, published JSON schema | None | No |

### Commands

| fallow | dallow | Status |
| --- | --- | --- |
| bare `fallow` runs everything | `dallow analyze` | Yes |
| `dead-code`, `dupes`, `health` | `dead-code`, `deps`, `circular`, `duplication`, `complexity` | Yes |
| `--only`, `--skip` | One subcommand per check | Partial |
| `audit`, `review` | `analyze --changed-since` | Partial |
| `fix` with `--dry-run` | None | No |
| `watch` | None | No |
| `init`, `config`, `doctor` | None | No |
| `list` (entry points, files, workspaces) | None | No |
| `explain <issue-type>` | None | No |
| `trace`, `inspect`, `impact` | None | No |
| `migrate` (from knip, jscpd) | None | No |
| `schema` capability manifest | None | No |
| `flags`, `security`, `similar-code`, `mutation`, `viz`, `coverage`, `cloud`, `license` | Not planned | — |

### Integrations

| fallow | dallow | Status |
| --- | --- | --- |
| GitHub Action (`fallow-rs/fallow@v3`) | Annotations and SARIF upload documented in the README | Partial |
| GitLab CI template | [Example GitLab job](../README.md#gitlab-code-quality) | Partial |
| LSP server and VS Code extension | None | No |
| MCP server (`fallow-mcp`) | None | No |
| Git and agent hooks (`fallow hooks install`) | [Coding agent skill](../skills/dallow/SKILL.md) available without hooks | No |
| Node bindings | `package:dallow/dallow.dart` library API | Yes |
| 156 framework plugins | None | No |
| Incremental parse cache | Each run resolves from scratch | No |
| npm, cargo, Homebrew, Docker | `dart pub global activate`, compiled binaries from `tool/build.sh` | Partial |

## Suggested order of work

Ordered by how much each closes the gap for a typical Dart or Flutter team.

1. **Configuration depth.** Per-path `overrides`, declared `entry` points,
   and an `init` command that writes a starter `dallow.yaml`.
2. **Annotation-driven entrypoints.** Generated code and
   `@pragma('vm:entry-point')` are handled. A configurable list of
   annotations that mark a symbol as used would cover the remaining
   false positives in Flutter apps.
3. **Duplication gates.** `--min-lines` and a `--threshold` percentage gate.
4. **An `unused-file` kind** so a dead
   file is one finding instead of many.
5. **Auto-fix.** Support removing unused dependencies from `pubspec.yaml` and
   unused private top-level symbols, with `--dry-run` for review.
6. **Architecture boundaries** with layered and feature-first presets.
7. **Cognitive complexity and hotspots.** Churn multiplied by complexity is
   fallow's most actionable health output.
8. **CI integration.** Publish a GitHub Action wrapping the SARIF flow.
9. **Cross-package analysis.** Track symbols used only by sibling packages,
   including references from their tests.
10. **Editor and agent integrations.** An `analysis_server_plugin` would
    surface findings in Dart IDEs. An MCP server could complement the
    existing coding agent skill.

## Not applicable to Dart

The comparison excludes JavaScript framework checks, pnpm catalog and
override rules, CSS and Tailwind analytics, TypeScript-to-JavaScript
duplication, `type-only` dependencies and licensed cloud features.
