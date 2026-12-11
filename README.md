# clanker

Small set of utilities and apps, coded by AI

## Projects

| Project | Kind | Stack | Install |
|---|---|---|---|
| [airdrop](airdrop/) | CLI | Objective-C | `brew install chichou/tap/airdrop` |
| [qr](qr/) | CLI | C | `brew install chichou/tap/qr` |
| [mooring](mooring/) | macOS menu bar app | Swift / Xcode | `brew install --cask chichou/tap/mooring` |
| [rec](rec/) | macOS app | Swift / SwiftPM | `brew install --cask chichou/tap/rec` |
| [panicroom](panicroom/) | macOS app + CLI | Swift / SwiftPM | `brew install --cask chichou/tap/panicroom` |

- **airdrop**: invoke AirDrop from the command line.
- **qr**: tiny dependency-free C tool that renders QR codes as bitmaps directly in the terminal (iTerm2 inline images and the kitty graphics protocol; macOS, Linux and Windows Terminal).
- **mooring**: menu bar utility for managing [iproxy](https://libimobiledevice.org/) instances.
- **rec**: record a single window as a product demo video sized for YouTube, X, TikTok and Reels.
- **panicroom**: analyze iOS crash logs (`.ips`, `.crash`, `.panic`) with grouping, search and symbolication.

The macOS apps are not notarized yet, so Gatekeeper may block the first launch. See each project's README.

## Layout and releases

Each project lives in its own top-level folder with its own README and `VERSION` file.
Every project has a workflow in `.github/workflows/<project>-release.yml` that builds on
changes under that folder and publishes a GitHub release when you push a tag named
`<project>-vMAJOR.MINOR.PATCH` (the tag must match the project's `VERSION`). Homebrew
formulae and casks live in [ChiChou/homebrew-tap](https://github.com/ChiChou/homebrew-tap).

## Disclaimer

The code in this repository was generated with assistance from AI tools. It is provided “as is,” without guarantees of correctness, security, reliability, or fitness for any particular purpose. Review and test the code carefully before using it, especially in production or safety-critical environments. Use it at your own risk.