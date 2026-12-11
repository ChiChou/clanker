# AppCatch

A small macOS utility that watches Apple Configurator for downloaded IPA files and saves local copies.

<img src="images/screenshot.png" width="720" alt="AppCatch showing a copied IPA and its context menu">

## Features

- Detects IPA archives as Apple Configurator downloads them and copies them out
- Shows each app's icon and metadata, read straight from the archive
- Search and sort the list of caught IPAs

On first launch, macOS asks you to grant access to Configurator's container directory (TCC).

## Build

Requires macOS 27 and Xcode. Open `AppCatch.xcodeproj` and run the `AppCatch` scheme. Xcode resolves [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) through Swift Package Manager.

## Debugging

`scripts/watch-configurator.cjs` logs file events in Configurator's container, with names and ZIP signatures only. Run it with Node from a terminal that has Full Disk Access.
