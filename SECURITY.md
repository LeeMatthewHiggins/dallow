# Dependency security

The repository maintainer owns dependency updates and advisory triage.

[Dependency advisories](https://github.com/LeeMatthewHiggins/dallow/actions/workflows/dependency-advisories.yml)
runs every Monday at 06:17 UTC and on pull requests that change the
manifest or these checks. Maintainers can also run it from the Actions tab.
Each run resolves the package on stable Dart and checks the resulting
`pubspec.lock` with [OSV-Scanner](https://google.github.io/osv-scanner/).
The run log records the dependency versions and scan result. It covers that
resolution. Applications using Dallow may resolve different versions.

Dependabot checks pub and GitHub Actions weekly for updates. Review the
release notes and wait for CI before merging an update. For a security
advisory, check whether the affected version is in use, update to a fixed
version and rerun the scan. Record any remaining exposure and remediation
plan in the advisory or a private maintainer discussion.

Repository owners manage Dependabot alerts separately under Settings →
Security. Enable the dependency graph and Dependabot alerts there and
verify the [alerts page](https://github.com/LeeMatthewHiggins/dallow/security/dependabot).
The update configuration alone cannot enable alerts.
