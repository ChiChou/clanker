# Mooring

A macOS menu bar utility for managing [iproxy](https://libimobiledevice.org/) instances.

<img src="images/menu.png" width="326" alt="Mooring menu bar popover">

## Features

- Create and stop iproxy port forwards with one click
- Target a device by UDID, over USB or the network
- iproxy and its dependencies are bundled, so no Homebrew install is needed

## Build from Source

Mooring bundles iproxy by downloading the latest nightly builds from [libimobiledevice](https://github.com/libimobiledevice) GitHub Actions. Developers must fetch the binaries before building.

### Dev Dependencies

| Tool | Purpose |
|---|---|
| `gh` | GitHub CLI — downloads nightly artifacts from Actions |
| `jq` | JSON processor — parses GitHub API responses |
| Xcode | Provides `tar`, `install_name_tool`, `codesign`, Swift toolchain |

### Quick Setup

```bash
brew install gh jq
gh auth login
bash Scripts/setup.sh
```

The setup script downloads the latest [libplist](https://github.com/libimobiledevice/libplist), [libimobiledevice-glue](https://github.com/libimobiledevice/libimobiledevice-glue), [libusbmuxd](https://github.com/libimobiledevice/libusbmuxd), and [libimobiledevice](https://github.com/libimobiledevice/libimobiledevice) macOS artifacts into `.cache/libimobiledevice/`. Re-run it to update to newer builds.

Then open `Mooring.xcodeproj` in Xcode and build.

## Licenses

Mooring bundles the following LGPL-2.1 licensed libraries from the libimobiledevice project:

- libplist
- libimobiledevice-glue
- libusbmuxd (includes `iproxy`)

The full license text is included in the app bundle at `Contents/Resources/usbmuxd/LGPL-2.1.txt`. Source code is available from the links above.
