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

### [handlers](handlers/)

Enumerate URL schemes, file associations, app extensions and launch agents with their icon, bundle, path and code signature, separate Apple from third-party apps, flag stale registrations, unsigned handlers and hijacked defaults, and clean up what removed apps leave behind. Swift, SwiftPM.

<img src="handlers/images/screenshot.png" width="720" alt="Handlers showing app extensions grouped by app">

## Releases

Each project has its own folder with a README and a `VERSION` file. Pushing a tag named `<project>-vMAJOR.MINOR.PATCH` runs `.github/workflows/<project>-release.yml`, which builds the project and publishes a GitHub release. The tag must match the project's `VERSION`. Homebrew formulae live in [ChiChou/homebrew-tap](https://github.com/ChiChou/homebrew-tap).

## Disclaimer

The code in this repository was generated with assistance from AI tools. It is provided "as is", without guarantees of correctness, security, reliability, or fitness for any particular purpose. Review and test it carefully before use, especially in production or safety-critical environments. Use it at your own risk.
