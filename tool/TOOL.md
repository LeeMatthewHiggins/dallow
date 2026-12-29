---
name: dallow
description: Check Dart and Flutter packages for dead code, dependency issues, import cycles, duplication and complexity. Print reports for people, scripts, GitHub Actions or GitLab and generate SVG score badges.
platforms:
  linux-amd64:  bin/dallow-linux-amd64
  linux-arm64:  bin/dallow-linux-arm64
  darwin-arm64: bin/dallow-darwin-arm64
---

# dallow

dallow checks Dart and Flutter packages and gives each package a health
score from 0 to 100.

## Before running

Make a Dart SDK available on `PATH`, through `DART_SDK` or via Flutter's
bundled SDK. In the target package, run `dart pub get` or `flutter pub get`
and generate any missing source files.

## Usage

```sh
.dw/tools/dallow/bin/run <command> [path] [flags]
```

The path defaults to the working directory. Use `--version` to see the
dallow and analyzer versions in the binary.

| Command | Purpose |
| --- | --- |
| `analyze` | All enabled checks and the overall health score |
| `init` | Create a commented `dallow.yaml` and refuse to overwrite an existing file |
| `config` | Print the effective YAML settings, their source and flag overrides |
| `fix` | Preview or apply safe edits to simple dependencies and private declarations in one package |
| `dead-code` | Unreachable symbols, members and whole files |
| `deps` | Unused, missing or misplaced dependencies |
| `circular` | Import and export cycles |
| `boundaries` | Configured import and export rules |
| `duplication` | Repeated token blocks |
| `complexity` | Cyclomatic and cognitive complexity. Only cyclomatic complexity affects the score |

### Flags

| Flag | Purpose | Default |
| --- | --- | --- |
| `-f, --format` | `console`, `json`, `markdown`, `sarif`, `github-annotations` or `codeclimate` | `console` |
| `--badge` | Write a score badge to `<file.svg>` (`analyze` only) | off |
| `--fail-on` | `error`, `warning`, `info` or `never` | `error` |
| `-r, --recursive` | Scan member packages in a melos workspace, pub workspace or nested package tree | off |
| `--workspace` | Select members by name or path glob, repeat for more patterns and prefix exclusions with `!` | All |
| `--changed-workspaces` | Select packages changed in `<ref>...HEAD` | All |
| `--changed-since` | Keep findings in files changed since a Git ref plus package-wide and `pubspec.yaml` findings | off |
| `--baseline` | Suppress findings recorded in the given baseline | off |
| `--write-baseline` | Save current findings to the given file and exit `0` | off |
| `--max-cycle-size` | Skip cycles larger than this many files | unlimited |
| `--min-block-size` | Minimum repeated block size in tokens | `50` |
| `--min-lines` | Minimum line span of each repeated block | `1` |
| `--threshold` | Fail above this duplication percentage (0–100), even with `--fail-on never` | Off |
| `-c, --config` | Use the given settings file for every package | `dallow.yaml` |
| `--include-tests` | Scan test directories for duplication | off |
| `--include-generated` | Include generated files in reports and scores | off |
| `--hotspots` | Rank files by commits times complexity with `complexity` | off |
| `--since` | Git date for hotspot history | 6 months ago |
| `--min-commits` | Minimum commits per hotspot | 1 |
| `--top` | Maximum number of hotspots | 10 |
| `--max-complexity` | Report functions above this cyclomatic complexity | `10` |
| `--max-cognitive` | Report functions above this cognitive complexity (`complexity.max-cognitive`) | `15` |
| `--allow-unresolved` | Continue with warnings for unresolved source | off |
| `--report-unused-ignores` | Report `dallow-ignore` comments that suppressed nothing | off |

Both workspace selectors imply `--recursive` and compose with `--changed-since`
and `--baseline`. Unmatched `--workspace` patterns exit `64` and list
available packages. If no selected member changed, `--changed-workspaces`
exits `0`. A baseline written after a scan covers only the selected members.

With `-r`, the dead-code check follows references from selected siblings,
including their tests. Run `pub get` first and check the full workspace
before deleting a symbol.

Set `boundaries.preset` to `layered` or `feature-first`, or define
`boundaries.zones` and `boundaries.rules`. A forbidden import or export
and a file outside every zone each produce a `boundary-violation` warning.

A package's `dallow.yaml` can set `exclude` globs, `fail-on`, per-kind
`rules`, ignored dependencies and thresholds. Use `entry` globs for files
called externally. In `overrides`, each item pairs `files` globs with
`rules`. The last match for each kind wins. Flags take precedence.
Set `dead-code.used-annotations` to names such as `RoutePage` or `injectable`
to keep annotated declarations and all members of annotated types.

Use `config [path]` with the same settings flags to inspect them.
An explicit `--config` wins over the package file and workspace fallback.
Use `config -r` to see each member with the shared workspace gate.
Use `// dallow-ignore: <kind>` on a finding's line or the line above it
to suppress that kind. A bare `// dallow-ignore` suppresses all kinds.
Use `// dallow-ignore-file: circular-import` anywhere in the reported file
for a finding without a line. To cover a block, put
`// dallow-ignore-start: duplicate-code` above it and `// dallow-ignore-end`
below it. Only findings that start in the range match. Both forms accept
comma-separated kinds. Omit the colon and list to suppress all kinds.

### Reports and CI

```sh
.dw/tools/dallow/bin/run analyze . --format json --fail-on never
.dw/tools/dallow/bin/run analyze packages/dw_cli --fail-on warning
```

The first command prints a JSON object with a `summary` and a `findings`
array. Each finding has `kind`, `severity` and `message`, plus `file`, `line`
and `symbol` when available. Recursive runs add `package`. A `project-health`
finding includes a numeric `score` and a string `grade`.
The dead-code check groups unreachable declarations in a wholly unused
file into one `unused-file` warning. Configure this kind separately under
`rules`.

The second command exits `1` for warnings or errors. Reports go to stdout
and diagnostics to stderr. The check commands write files only with
`--badge` or `--write-baseline`.

Preview changes with `fix . --dry-run`. Review dependencies used by tools
or assets before applying with `fix .`. Run `pub get`, analysis and tests
after applying the changes.

If `analyze` or `deps` finds an invalid `pubspec.yaml`, it reports an
`unparseable-pubspec` error and skips that package. Recursive scans continue
with the remaining packages.

The dependency check warns about unused dev dependencies
(`unused-dev-dependency`) and regular dependencies used only outside
`lib/`, `bin/`, `hook/` and `web/` (`test-only-dependency`). Set their severity under
`rules`. Use `dependencies.ignore` for extra tools used without imports.

Use `complexity . --hotspots` in a Git checkout to prioritise frequently
changed, complex files. Choose console, Markdown or JSON. The JSON
`hotspots` array is separate from the findings and never affects the gate.

For `analyze` and `duplication`, read `summary.duplicationPercent` in JSON.
Set `duplication.min-lines` and `duplication.threshold` in `dallow.yaml`
to keep the same limits across runs.

### Score badge

```sh
.dw/tools/dallow/bin/run analyze . --badge dallow.svg --fail-on never
```

The [badge](https://github.com/LeeMatthewHiggins/dallow#score-badge) shows the
package score after inline suppressions and before changed-file filtering
or baselines. Relative paths start in the working directory. dallow creates
missing directories and keeps the usual report and exit policy.

Use one package per badge. Keep `project-health` enabled and run separately
from `--recursive` and `--write-baseline`. Commit the SVG beside the project
README and add this Markdown.

```md
[![Dallow score](dallow.svg)](https://pub.dev/packages/dallow)
```

### Exit codes

| Code | Meaning |
| --- | --- |
| `0` | The command completed and any gates passed |
| `1` | A gate failed or files changed during `fix` |
| `64` | Invalid arguments, configuration, Git ref or baseline, or a badge or config write failure |
| `69` | No Dart SDK found at runtime |
| `70` | Unexpected analysis failure. See stderr for the path and error |
| `78` | Unresolved source. Run `pub get` and check imports, exports and generated files |
