# dallow examples

Install dallow once with Dart 3.11 or later. Run the remaining commands from
the root of the package you want to check. For Flutter, use `flutter pub get`
in place of `dart pub get`.

```sh
dart pub global activate dallow
dart pub get
dallow analyze .
```

To run the checks from Dart code, see [example.dart](example.dart).

## Add a score badge to your README

Generate an SVG showing your package's health score and letter grade.

```sh
dallow analyze . --badge dallow.svg --fail-on never
```

Commit `dallow.svg` alongside your README and add this Markdown to the README.

```md
[![Dallow score](dallow.svg)](https://pub.dev/packages/dallow)
```

Rerun the command and commit the updated SVG when your score changes.
The [score badge](../README.md#score-badge) uses the whole package, even
when you filter the report. Use a separate file for each package in a
monorepo.

```sh
dallow analyze packages/app --badge docs/app.svg --fail-on never
```

This creates `docs/` in the working directory if needed. Use
`docs/app.svg` as the image path in the repository's root README.

## Run a single check

```sh
dallow dead-code      # unreachable symbols and members
dallow deps           # unused, missing or misplaced dependencies
dallow circular       # import and export cycles
dallow duplication    # repeated blocks of code
dallow complexity     # cyclomatic complexity and a complexity-only score
```

## Gate a pull request

Fail CI on warnings or errors in files changed since the branch split from
`origin/main`. This includes older findings in those files. Package-wide
and `pubspec.yaml` findings are always included.

```sh
dallow analyze . --changed-since origin/main --fail-on warning
```

To accept existing findings, capture them once and commit the baseline.
Use the second command in CI to check for findings outside that baseline.

```sh
dallow analyze . --write-baseline .dallow-baseline.json
dallow analyze . --baseline .dallow-baseline.json --fail-on warning
```

## Configure a package

Save project settings in `dallow.yaml` at the package root.

```yaml
exclude:
  - lib/l10n/**
fail-on: warning
complexity:
  max-complexity: 15
```

## Scan a monorepo

Use `-r` for a melos workspace, a pub workspace or nested packages.

```sh
dallow analyze -r . --fail-on warning
```

## Save a report

Use JSON for scripts or SARIF for code scanning. With `--fail-on never`,
findings leave the exit code at zero. Usage and analysis errors still fail.

```sh
dallow analyze . --format json --fail-on never > dallow.json
dallow analyze . --format sarif --fail-on never > dallow.sarif
```

See the [package README](../README.md) for the full flag reference, exit
codes and inline `dallow-ignore` comments.
