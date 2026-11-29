Welcome to the Deskflow Help!

## Introduction
* [Homepage](https://deskflow.org) - Project home page
* [Code](https://github.com/deskflow/deskflow) - Read the code

## User Guides
* [Configuration] - Configuration files
* [Connecting across networks] - When two computers cannot reach each other: tests, causes, options, a request for IT
* [Raising Issues] - What to do if you have found an issue.
* [Security Policy] - Our policy around security related topics

## Updates

This fork reserves even patch numbers for macOS and odd patch numbers for Windows. Direct macOS installations
therefore consider only even releases, and Windows considers only odd releases. Linux keeps its existing
manual-update behavior without applying that parity rule.

Deskflow checks the latest stable release of the `subeom/deskflow` fork. If that release belongs to the other
platform, it searches the bounded, pinned release list until it finds the newest compatible stable release.
An exhausted search proves there is no newer compatible release; an incomplete or invalid search reports an
error instead of silently treating the platform as current.

For an eligible direct macOS installation, Deskflow downloads, verifies, and stages the exact CPU-architecture
DMG, then waits for the `Install and restart` confirmation. It does not install an update in the background.
Homebrew and other package-managed macOS installations remain manual. Windows x64/ARM64 and Linux show the
exact compatible stable release page but do not execute MSI or package files. Open the
[fork stable releases](https://github.com/subeom/deskflow/releases) and use the package manager that owns the
installation.

Automatic staging accepts only manually published fork DMGs that carry the exact `SHA256SUMS.txt` and the pinned
self-signed Deskflow certificate. Upstream/standard CI artifacts keep their `sums.txt` and notarized signing
path; they are manual-only and are never mistaken for a fork auto-install candidate.

## Getting help online

* View the [Wiki](https://github.com/deskflow/deskflow/wiki) Online resource

### Chat with us
* Main discussion on Matrix: [`#deskflow:matrix.org`](https://matrix.to/#/#deskflow:matrix.org) ([Matrix clients](https://matrix.org/ecosystem/clients/))
* Discussion also happens on IRC: `#deskflow` or `#deskflow-dev` on [Libera Chat](https://libera.chat/)
* Start a [new discussion](https://github.com/deskflow/deskflow/discussions) on our GitHub project.

[Configuration]:Configuration.md
[Connecting across networks]:connecting-across-networks.md
[Raising Issues]:Issues.md
[Security Policy]:Security.md

