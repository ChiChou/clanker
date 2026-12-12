# clanker

A small collection of utilities and apps for macOS and the terminal, written with AI assistance.

## Command-line tools

### [airdrop](airdrop/)

Share files and URLs with Apple devices through AirDrop.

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

A menu bar utility for managing [iproxy](https://libimobiledevice.org/) instances, with iproxy bundled.

<img src="mooring/images/menu.png" width="326" alt="Mooring menu bar popover">

### [rec](rec/)

Record a single window as a demo video. Instant mode saves a ready-to-post video for YouTube, X, TikTok or Reels; Studio mode keeps the full recording so you can add zooms and render again later.

<img src="rec/images/screenshot.png" width="720" alt="Rec window picker with Instant and Studio modes">

### [panicroom](panicroom/)

Analyze iOS crash logs: duplicates are merged into issues, with search, a dashboard and symbolication.

<img src="panicroom/images/dashboard.png" width="720" alt="PanicRoom dashboard with synthetic sample data">

### [appcatch](appcatch/)

Catch the IPA files Apple Configurator downloads and keep local copies, with icons and metadata read from the archive.

<img src="appcatch/images/screenshot.png" width="720" alt="AppCatch showing a copied IPA and its context menu">

### [stethoscope](stethoscope/)

See how a Mac is wired: which app opens each URL scheme and file type, what runs at login, what loads into system processes, and which certificates, profiles and network overrides are in place.

<img src="stethoscope/images/screenshot.png" width="720" alt="Stethoscope showing the App Store inspector with its URL schemes">

## Disclaimer

Provided as is, without warranty. Review the code before relying on it.
