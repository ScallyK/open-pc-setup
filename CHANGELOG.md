# Changelog

All notable changes are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Fixed

- A PC whose setup was restarted but not completed no longer shows "The setup drive was not found" at every sign-in once it leaves the shop. When the drive is missing, setup now stops opening at sign-in; run `PC Setup.cmd` on the drive to continue.

## [1.0.0] - 2026-12-11

First public release.

### Known issues

- Cinebench runs but its score is not captured, because it prints the score only to a console window.
- Intel XTU does not install through winget, because its download is refused.