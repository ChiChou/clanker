# Rec

![Badge](https://img.shields.io/badge/AI_Slop-Yes-red)

A small macOS utility for recording product demo videos of a single window, sized for the platform you're posting to.

<img src="images/screenshot.png" width="720" alt="Rec window picker with Instant and Studio modes">

## Features

- **Instant** mode saves a ready-to-post video cropped to YouTube, X, TikTok or Reels sizes.
- **Studio** mode keeps the full, uncropped recording with mouse data, so you can add zooms, change the size and render again later.
- Records only the target app, so Rec's own countdown and controls stay out of the video.

## Requirements

macOS 15 or later (uses ScreenCaptureKit's `SCRecordingOutput`). Rec asks for Screen Recording and Accessibility access on first launch.

## Build

```sh
./scripts/bundle.sh   # ad-hoc signed build/Rec.app
swift test
```

Set `CODESIGN_IDENTITY` to keep permissions across rebuilds.
