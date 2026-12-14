# Security policy

Report vulnerabilities privately. Use the repository’s **Security → Report a vulnerability** button when available. If private reporting is disabled, open an issue asking for a private contact channel. Keep all technical details private until a maintainer provides one. If the report involves a maintainer, contact a different maintainer privately.

## What to include

- Affected release or commit, Windows build, PowerShell version, privilege level and language mode.
- What should have been protected, what happened and the minimum conditions required.
- Safe reproduction steps using synthetic files in a disposable VM. Describe the expected and actual result and any workaround.

Remove personal paths, identifiers, credentials and financial data. Never attach raw settings, donations, logs, registry exports, backup archives or a disk image. Avoid reproducing the issue on a production machine.

## Handling a report

Maintainers should acknowledge the report privately, confirm affected versions, agree on disclosure timing with the reporter and add a regression test before releasing a fix. Focus testing on the latest release and current development branch. State the affected versions, mitigation and fix in the advisory. Publish credit only with consent.

## If a change looks unsafe

Cancel the preview. Keep the original data and backups intact. If the problem involves a moved folder, preserve the junction and both copies. Do not rerun cleanup or repair to collect more evidence. See [rollback limitations](README.md#rollback).
