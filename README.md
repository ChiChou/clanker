# clanker

A small collection of utilities and apps for macOS and the terminal, written with AI assistance.

## Command-line tools

### [airdrop](airdrop/)

Share files and URLs with Apple devices through AirDrop. Objective-C.

```sh
brew install chichou/tap/airdrop
```

### [qr](qr/)

A tiny dependency-free C tool that draws QR codes right in the terminal, using iTerm2 inline images or the kitty graphics protocol.

```sh
brew install chichou/tap/qr
```

## macOS apps

The apps are built from source for now. They will join the Homebrew tap once notarization is set up.

### [mooring](mooring/)

A menu bar utility for managing [iproxy](https://libimobiledevice.org/) instances, with iproxy bundled. Swift, Xcode.

<img src="mooring/images/menu.png" width="326" alt="Mooring menu bar popover">

### [rec](rec/)

Record a single window as a demo video. Instant mode saves a ready-to-post video for YouTube, X, TikTok or Reels; Studio mode keeps the full recording so you can add zooms and render again later. Swift, SwiftPM.

<img src="rec/images/screenshot.png" width="720" alt="Rec window picker with Instant and Studio modes">

### [panicroom](panicroom/)

Analyze iOS crash logs: duplicates are merged into issues, with search, a dashboard and symbolication. Swift, SwiftPM.

<img src="panicroom/images/dashboard.png" width="720" alt="PanicRoom dashboard with synthetic sample data">

### [appcatch](appcatch/)

Catch the IPA files Apple Configurator downloads and keep local copies, with icons and metadata read from the archive. Swift, Xcode.

<img src="appcatch/images/screenshot.png" width="720" alt="AppCatch showing a copied IPA and its context menu">

### [stethoscope](stethoscope/)

Inspect how a Mac is wired: URL schemes and file associations with the app that really opens them, app extensions, login items, launch agents and daemons, plug-ins loaded into system processes, installer packages, hand-trusted certificates, network overrides and configuration profiles. Separates Apple from third-party code, flags stale registrations, unsigned handlers and hijacked defaults, and removes only what it can prove is orphaned. Swift, SwiftPM.

<img src="stethoscope/images/screenshot.png" width="720" alt="Stethoscope showing the App Store inspector with its URL schemes">

## Releases

Each project has its own folder with a README and a `VERSION` file. Pushing a tag named `<project>-vMAJOR.MINOR.PATCH` runs `.github/workflows/<project>-release.yml`, which builds the project and publishes a GitHub release. The tag must match the project's `VERSION`. Homebrew formulae live in [ChiChou/homebrew-tap](https://github.com/ChiChou/homebrew-tap).

## Disclaimer

The code in this repository was generated with assistance from AI tools. It is provided "as is", without guarantees of correctness, security, reliability, or fitness for any particular purpose. Review and test it carefully before use, especially in production or safety-critical environments. Use it at your own risk.
