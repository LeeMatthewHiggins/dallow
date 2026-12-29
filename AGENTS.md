# dallow for agents

dallow is a command-line tool that finds dead code, dependency drift,
circular imports, duplicated code and complexity hot spots in Dart and Flutter
packages.

## Using dallow on a project

Follow [skills/dallow/SKILL.md](skills/dallow/SKILL.md) to interpret findings,
configure checks and set up a CI gate. To get a JSON report, run these
commands in the target package with Dart 3.11 or later. For Flutter packages,
use `flutter pub get` for the second step.

```sh
dart pub global activate dallow
dart pub get
dallow analyze . --format json --fail-on never
```

To add a [score badge](README.md#score-badge) to a project's README, run
`dallow analyze . --badge dallow.svg --fail-on never`. Each badge covers
one package.

- [README.md](README.md) covers the CLI, configuration, scoring and reachability.
- [Reference runs](doc/open-source-runs.md) show results on five open-source projects.
- [Feature comparison](doc/fallow-parity.md) compares dallow with fallow.

## Working on this repository

| Path | Contents |
| --- | --- |
| `bin/dallow.dart` | CLI flags, exit codes and the gate |
| `lib/src/checks/` | One file per check |
| `lib/src/graph/code_graph.dart` | The resolved symbol graph the checks read |
| `lib/src/config/` | `dallow.yaml`, generated-code detection |
| `lib/src/gate/` | Baseline, `--changed-since`, `dallow-ignore` |
| `lib/src/report/` | Text, JSON, Markdown, SARIF, GitHub and GitLab reports, SVG badges |
| `test/fixtures/` | One small package per behaviour under test |
| `tool/reference_runs.dart` | Regenerates `doc/open-source-runs.md` and `doc/runs/` |

Run all four checks before finishing a change. They must pass.

```sh
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
dart run bin/dallow.dart analyze . --fail-on warning --badge doc/dallow.svg
```

Include the regenerated badge if it changed. CI compares it with a fresh
render and runs `dart pub publish --dry-run` from a clean checkout.

### Conventions

- Lints come from `very_good_analysis`.
- Use named constants grouped in private classes.
- Keep functions under a cyclomatic complexity of 10. dallow gates itself.
- A false "dead" finding is worse than a missed one. A fix for a false
  positive comes with a fixture under `test/fixtures/` and a test that fails
  without it.
- A new flag, finding kind or exit code is documented in `README.md`,
  `skills/dallow/SKILL.md` and `tool/TOOL.md`. `test/agent_docs_test.dart`
  fails when the skill falls behind the CLI.
- Commits follow Conventional Commits.
