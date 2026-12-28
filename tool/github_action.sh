#!/usr/bin/env bash
set -euo pipefail

case "$CHECK" in
  analyze|dead-code|deps|duplication|circular|complexity) ;;
  *) echo 'Select a Dallow analysis command.' >&2; exit 64 ;;
esac
if [[ "$REF" == auto ]]; then REF="$BASE"; fi
if [[ "$REF" == -* ]]; then echo 'Invalid Git ref.' >&2; exit 64; fi
if [[ "$UPLOAD" == true && "$FORMAT" != sarif ]]; then
  echo 'Set format to sarif to enable SARIF uploads.' >&2
  exit 64
fi

# Annotation filenames are repository-relative even when the CLI is
# pointed at a nested project. The SARIF step uses checkout_path instead.
export DALLOW_GITHUB_PROJECT="$PROJECT"

args=("$CHECK" "$GITHUB_WORKSPACE/$PROJECT" "--format=$FORMAT" "--fail-on=$FAIL_ON")
if [[ -n "$REF" ]]; then args+=("--changed-since=$REF"); fi
case "$RECURSIVE" in
  true) args+=(--recursive) ;;
  false) ;;
  *) echo 'recursive must be true or false.' >&2; exit 64 ;;
esac

cli=(dart "--packages=$GITHUB_ACTION_PATH/.dart_tool/package_config.json" "$GITHUB_ACTION_PATH/bin/dallow.dart")
if [[ "$UPLOAD" != true ]]; then
  exec "${cli[@]}" "${args[@]}"
fi

report="$(mktemp "$RUNNER_TEMP/dallow.XXXXXXXX")"
status=0
"${cli[@]}" "${args[@]}" > "$report" || status=$?
if [[ "$status" -le 1 && -s "$report" ]]; then
  mv "$report" "$report.sarif"
  echo "sarif=$report.sarif" >> "$GITHUB_OUTPUT"
fi
exit "$status"
