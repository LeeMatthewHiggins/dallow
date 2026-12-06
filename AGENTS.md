# dallow for agents

dallow is a command-line tool that finds dead code, dependency drift,
circular imports, duplicated code and complexity hot spots in Dart and Flutter
packages.

## Using dallow on a project

Follow [skills/dallow/SKILL.md](skills/dallow/SKILL.md). It covers
installation, the commands, the JSON output, what each finding kind means and
how to act on it, configuration, suppression and exit codes.

The short version:

```sh
dart pub global activate dallow
dart pub get
dallow analyze . --format json --fail-on never
```

Further reference:

- [README.md](README.md): every flag, `dallow.yaml`, the health score formula
  and what counts as used.
- [doc/open-source-runs.md](doc/open-source-runs.md): what dallow reports on
  five well-known projects.
- [doc/fallow-parity.md](doc/fallow-parity.md): what dallow does and does not
  do, compared with fallow.

## Working on this repository

| Path | Contents |
| --- | --- |
| `bin/dallow.dart` | The CLI: flags, exit codes, the gate |
| `lib/src/checks/` | One file per check |
| `lib/src/graph/code_graph.dart` | The resolved symbol graph the checks read |
| `lib/src/config/` | `dallow.yaml`, generated-code detection |
| `lib/src/gate/` | Baseline, `--changed-since`, `dallow-ignore` |
| `lib/src/report/` | Console, JSON, Markdown and SARIF output |
| `test/fixtures/` | One small package per behaviour under test |
| `tool/reference_runs.dart` | Regenerates the pages under `doc/` |

Before finishing a change, all of these must pass:

```sh
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
dart run bin/dallow.dart analyze . --fail-on warning
```

Conventions:

- Lints come from `very_good_analysis`.
- Name constants and group them in private classes; avoid literal values.
- Keep functions under a cyclomatic complexity of 10. dallow gates itself.
- A false "dead" finding is worse than a missed one. A fix for a false
  positive comes with a fixture under `test/fixtures/` and a test that fails
  without it.
- A new flag, finding kind or exit code is documented in `README.md`,
  `skills/dallow/SKILL.md` and `tool/TOOL.md`. `test/agent_docs_test.dart`
  fails when the skill falls behind the CLI.
- Commits follow Conventional Commits.
