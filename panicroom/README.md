# PanicRoom

A native macOS app for analyzing iOS crash logs (`.ips`, `.crash`, `.panic`).

![PanicRoom dashboard](images/dashboard.png)

_Screenshot uses synthetic sample logs._

## Features

- Reads local folders or copies logs straight from a connected iPhone
- Merges duplicates and groups reports into issues by signature
- Filters, full-text search (SQLite FTS5) and a dashboard with automatic insights
- Symbolication against dSYMs, `.xcarchive` bundles and Xcode device symbols
- A CLI, `panicroom-cli`, sharing the same core library

## Build

Requires macOS 14+ and Xcode (Swift 6 toolchain). Device import needs `brew install libimobiledevice`.

```sh
./scripts/build-app.sh
open build/PanicRoom.app
```

## Layout

- `Sources/PanicRoomCore`: parser, signatures, analytics, SQLite store, symbolicator
- `Sources/PanicRoom`: SwiftUI app
- `Sources/PanicRoomCLI`: command-line front end
- `Tests/PanicRoomCoreTests`: unit tests

The index lives in `~/Library/Application Support/PanicRoom/`; set `PANICROOM_DATA_DIR` to move it.
