# clanker

A small collection of utilities and apps for macOS and the terminal, written with AI assistance.

## Projects

| Project | What it does | Kind | Stack | Install |
|---|---|---|---|---|
| [airdrop](airdrop/) | Send files over AirDrop from the command line | CLI | Objective-C | `brew install chichou/tap/airdrop` |
| [qr](qr/) | Render QR codes as bitmaps right in the terminal | CLI | C | `brew install chichou/tap/qr` |
| [mooring](mooring/) | Manage [iproxy](https://libimobiledevice.org/) instances from the menu bar | Menu bar app | Swift / Xcode | [Build from source](mooring/) |
| [rec](rec/) | Record a single window as a demo video sized for YouTube, X, TikTok and Reels | macOS app | Swift / SwiftPM | [Build from source](rec/) |
| [panicroom](panicroom/) | Analyze iOS crash logs with grouping, search and symbolication | macOS app | Swift / SwiftPM | [Build from source](panicroom/) |
| [appcatch](appcatch/) | Catch IPA files that Apple Configurator downloads and keep local copies | macOS app | Swift / Xcode | [Build from source](appcatch/) |

The macOS apps will join the Homebrew tap once notarization is set up.

## Mooring

<img src="mooring/images/menu.png" width="326" alt="Mooring menu bar popover">

Create and stop `iproxy` port forwards with one click, target a device by UDID, and choose USB or network mode. `iproxy` is bundled, so no Homebrew install is needed at runtime.

## Rec

<img src="rec/images/screenshot.png" width="720" alt="Rec window picker with Instant and Studio modes">

Pick a window and record it. Instant mode saves a video cropped for YouTube, X, TikTok or Reels. Studio mode keeps the full recording with mouse data, so you can add zooms and render again later.

## PanicRoom

<img src="panicroom/images/dashboard.png" width="720" alt="PanicRoom dashboard with synthetic sample data">

## AppCatch

<img src="appcatch/images/screenshot.png" width="720" alt="AppCatch showing a copied IPA and its context menu">

## More about each project

- **airdrop**: invoke AirDrop from the command line.
- **qr**: a tiny dependency-free C tool. It draws QR codes with iTerm2 inline images or the kitty graphics protocol, on macOS, Linux and Windows Terminal.
- **rec**: record one window as a demo video, ready to post or edited later in Studio mode.
- **appcatch**: watches Apple Configurator's container and copies out each IPA it downloads, with icons and metadata read from the archive.
- **panicroom**: reads `.ips`, `.crash` and `.panic` files, merges duplicates into issues, and shows a dashboard. It can also pull logs from a connected iPhone.

## Repository layout and releases

Each project has its own top-level folder with a README and a `VERSION` file.

Every project has a workflow at `.github/workflows/<project>-release.yml`. It runs only when you push a tag named `<project>-vMAJOR.MINOR.PATCH`: it builds the project and publishes a GitHub release. The tag must match the project's `VERSION`. Homebrew formulae live in [ChiChou/homebrew-tap](https://github.com/ChiChou/homebrew-tap).

## Disclaimer

The code in this repository was generated with assistance from AI tools. It is provided "as is", without guarantees of correctness, security, reliability, or fitness for any particular purpose. Review and test it carefully before use, especially in production or safety-critical environments. Use it at your own risk.
