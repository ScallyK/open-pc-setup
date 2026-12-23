# Contributing

Thanks for helping me make this project better! Bug reports from real builds are the most useful contribution: say which motherboard, CPU, GPU and Windows build you used, and attach the relevant part of `C:\ProgramData\PCSetup\logs\setup.log`. Remove REAL names, serial numbers and Wi-Fi names first. (Or other PII)

## Ground rules

- **Never erase a disk automatically.** Windows Setup must keep asking which disk to install to, and the build script must only ever write to a verified Ventoy drive.

- **No third-party binaries in the repository.** Add a pinned download with a checksum to the `tools` command in both `build/make-usb.sh` and `build/make-usb.ps1`, and a row in `docs/TOOLS.md` with the tool's licence.

- **Keep the two build scripts in step.** `make-usb.sh` (macOS and Linux) and `make-usb.ps1` (Windows) take the same commands and do the same work. A change to one needs the same change in the other. The region checks also appear in `payload/PCSetup/lib/Shop.ps1`, which the Shop settings window uses, so a change to those patterns goes in all three places.

- **No secrets in logs.** Wi-Fi passwords and Windows keys must never reach a log, a report or the customer's PC after setup.

- **Windows PowerShell 5.1:** setup scripts and `build/make-usb.ps1` must run on the PowerShell built into Windows, and stay ASCII-only (5.1 misreads UTF-8 files without a BOM).

- **Plain language** in anything a technician or customer reads.

## Development

```bash
# All tests (PowerShell 7 on macOS, Linux or Windows). Also runs the drive builder's tests and, when python3 is installed, the Python build script tests.
pwsh -NoProfile -File tests/run-tests.ps1

# The drive builder's tests on Windows' own PowerShell 5.1 (run this on Windows)
powershell -NoProfile -ExecutionPolicy Bypass -File tests\make-usb-tests.ps1

# Lint
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path payload -Recurse -Severity Error,Warning; Invoke-ScriptAnalyzer -Path build -Recurse -Severity Error,Warning"
shellcheck -x build/make-usb.sh
```

The tests run on any system. Windows commands such as `Get-Disk`, `robocopy` and `curl.exe` are replaced with small stand-ins, and anything a test writes to "the drive" goes to a temporary folder. Logic lives in plain functions (parsers, checks, the build sheet, the driver and app lists) so it can be tested this way. Add a test with every change to them. The Python build scripts are tested in `tests/test_*.py` with Python's built-in `unittest`. Anything touching hardware, drivers or Windows setup also needs a test build on a real PC; say in the pull request what you tested on.

## Pull requests

1. Fork, branch, and keep each pull request to one change.
2. Run the tests and linters above.
3. Update `CHANGELOG.md` under "Unreleased".
4. Sign off every commit (`git commit -s`). This certifies the [Developer Certificate of Origin](https://developercertificate.org/): that you wrote the change or have the right to submit it under the project's licence.

`master` is protected, so every change arrives through a pull request. It can be merged once both test jobs pass, every review comment is resolved and the maintainer approves. A new push clears earlier approvals. Tests on a pull request from a fork start after the maintainer allows them. For anything large, open an issue first so you don't spend time on a change that won't be merged.

By contributing, you agree that your contributions are licensed under the Apache License 2.0.

## Code of conduct

This project follows the [Contributor Covenant](CODE_OF_CONDUCT.md).