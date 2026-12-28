# dallow for Digital Workforce

Use this directory to package dallow as a Digital Workforce tool. The ZIP
contains native binaries and a [TOOL.md](TOOL.md) manifest. Digital Workforce
installs the tool under `.dw/tools/dallow/` with a `bin/run` launcher.

For a regular CLI installation or an SVG score badge, see the
[package README](../README.md#score-badge).

## Build

From the repository root, run the build script.

```sh
tool/build.sh
```

On Apple silicon, the script uses Dart 3.11 or later to build `darwin-arm64`.
It uses Docker with `dart:stable` for `linux-amd64` and `linux-arm64`.
The manifest lists only the binaries that built successfully. The script
stops if no binaries were built.

Before publishing, check the file list printed by the script to confirm
that `build/dallow-tool.zip` contains every platform you need.

## Publish to Digital Workforce

Upload the ZIP in the admin UI at `/workspace-items/add`. In agent mode,
`dw tool create` requires an execution credential and a task ID. Set
`ORG_ID` to the target organisation's ID before running this command.

```sh
dw tool create \
  --title "dallow" \
  --description "Check Dart and Flutter code and generate a project health score badge." \
  --zip-file build/dallow-tool.zip \
  --context organisation --entity-id "$ORG_ID"
```

Keep the title equal to the manifest name, `dallow`. If multiple tools
share the same name, the narrowest scope takes precedence.
