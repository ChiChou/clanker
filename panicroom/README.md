# PanicRoom

A native macOS app for analyzing iOS crash logs (`.ips`, legacy `.crash`, `.panic`).

- **Sources**: analyze any local folder (searched recursively, including `Retired/`, `ProxiedDevice-*` watch logs and sysdiagnose `crashes_and_spins`), drag & drop folders, Finder-synced logs (`~/Library/Logs/CrashReporter/MobileDevice`), or **copy logs straight off a connected, unlocked, trusted iPhone** (via libimobiledevice, logs are kept on the device).
- **Parsing**: every `.ips` flavour found in the samples: crashes (309), user faults (308), jetsam (298), CPU / disk-write resource reports (202/145), kernel panics (210), accessory/AirPods firmware crashes (305), reset counters (115) and generic diagnostics.
- **Grouping & de-duplication**: reports with the same incident id are merged (e.g. the same log in `Retired/` or copied twice). Reports are grouped into *issues* by signature: process + exception + the most meaningful frames (plumbing like `abort`/`objc_exception_throw` is skipped, the first app frame is preferred). System-policy kills (RunningBoard `0xdead10cc`, Carousel `0xc51bad01`, watchdog `0x8badf00d` …) are grouped by termination code instead of stack.
- **Filter bar**: one row above every view.
  - Column dropdowns (Kind, Process, Version, Cause, OS, Device) with checkboxes, counts, search, All/None and Only.
  - Saved Hide/Only rules as chips. *System terminations* are hidden by default, since they're the OS's call, not your bug. Presets hide telemetry, Apple processes, a termination namespace, a kind, a process or a single issue, or show *only* a process or issue. Right-click any report, issue or process row for Hide and Only actions.
  - The `N hidden` toggle temporarily reveals everything.
- **Index & search**: SQLite + FTS5 (trigram, substring match) over process, titles, exception messages, frames and ASI. Incremental re-indexing by mtime/size. Search syntax: free text plus `kind:` `process:` `version:` `os:` `device:` `exc:` `sig:` filters, `"quoted phrases"`, and `-term` / `-process:foo` negation.
- **Visualization & insights**: dashboard with per-day stacked timeline, top processes, kind breakdown, crash causes, time-of-day, OS/device tables, top issues with sparklines, and auto-derived insights (dominant crasher, spikes, new issues, issues persisting across versions, jetsam reasons, explanations of termination codes and exception types).
- **Symbolication**: `atos` against binaries located by UUID in configured dSYM/.xcarchive folders, Spotlight-indexed dSYMs, and Xcode's `iOS/watchOS DeviceSupport` symbols for system libraries. Resolves function, file and line.

## Build & run

```bash
./scripts/build-app.sh
```

```bash
open build/PanicRoom.app
```

Requires Xcode (Swift 6 toolchain), macOS 14+. For device import:

```bash
brew install libimobiledevice
```

## CLI

`panicroom-cli` shares the core library:

```bash
swift run panicroom-cli index logs
```

```bash
swift run panicroom-cli search CameraSession
```

```bash
swift run panicroom-cli show logs/Ceviche-2026-12-01-102057.ips --dsym ~/MyApp/dSYMs
```

```bash
swift run panicroom-cli devices
```

## Layout

- `Sources/PanicRoomCore`: parser (`IPSParser`), signatures, knowledge base, analytics/insights, filter rules, SQLite store, indexer, symbolicator, device importer.
- `Sources/PanicRoom`: SwiftUI app.
- `Sources/PanicRoomCLI`: command-line front end.
- `Tests/PanicRoomCoreTests`: unit tests (also parse every file under `logs/` when present).

The index lives in `~/Library/Application Support/PanicRoom/`; device copies go to its `Devices/` subfolder.
