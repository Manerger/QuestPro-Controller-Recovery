# Third-party material and license scope

The root [MIT License](LICENSE) covers original source code, scripts, and
documentation created for this repository. It does not relicense third-party
material, and no license is granted here beyond the rights its owner provides.

## AdbLib

`android/adblib/` is a vendored copy of
[cgutman/AdbLib](https://github.com/cgutman/AdbLib), with a small change to
`AdbConnection` adding a stream-based constructor for Android USB transport.
It remains under its own BSD-style license, reproduced in
[`android/adblib/LICENSE`](android/adblib/LICENSE).

## Meta compatibility Shell APKs

`compat/horizon-v210/Shell-*.apk` are unmodified Android packages built by
Meta. They are included for interoperability and recovery research and are
**not** licensed under the repository's MIT License. All rights remain with
their owner. Meta, Horizon, Quest, and related names are trademarks of Meta
Platforms, Inc. This is an independent community project, not affiliated with
or endorsed by Meta.

## Upstream project

This repository follows and extends
[moneymag14/QuestPro-Controller-Recovery](https://github.com/moneymag14/QuestPro-Controller-Recovery).
The upstream README is preserved for attribution at
[`docs/UPSTREAM_README.md`](docs/UPSTREAM_README.md) and remains the work of
its authors. At the time this notice was written, the upstream repository did
not declare a license; this repository's MIT License covers the original port
and additions here and does not purport to relicense upstream material.

## Electron and Node dependencies

Development uses Electron, electron-builder, and adm-zip. Their licenses (and
those of transitive dependencies) are recorded in
`electron/node_modules` / `electron/package-lock.json`. Packaged Electron
builds include Electron's own `LICENSE` and `LICENSES.chromium.html`.
