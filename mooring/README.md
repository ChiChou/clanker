# Mooring

A macOS menu bar utility for managing [iproxy](https://libimobiledevice.org/) instances.

<img src="images/menu.png" width="326" alt="Mooring menu bar popover">

## Features

- Create and stop iproxy port forwards with one click
- Target a device by UDID, over USB or the network
- iproxy and its dependencies are bundled, so no Homebrew install is needed

## Build

iproxy is bundled from libimobiledevice's nightly builds, so fetch it before building (needs `gh` and `jq`):

```sh
brew install gh jq
gh auth login
bash Scripts/setup.sh
```

Then open `Mooring.xcodeproj` and build. Re-run the script to update the bundled libraries.

## Licenses

Mooring bundles [libplist](https://github.com/libimobiledevice/libplist), [libimobiledevice-glue](https://github.com/libimobiledevice/libimobiledevice-glue) and [libusbmuxd](https://github.com/libimobiledevice/libusbmuxd) (which provides `iproxy`), all under LGPL-2.1. The license text ships in the app at `Contents/Resources/usbmuxd/LGPL-2.1.txt`.
