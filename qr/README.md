# qr

A tiny dependency-free C tool that renders QR codes as bitmaps directly in the terminal, using iTerm2 inline images or the kitty graphics protocol (WezTerm and Windows Terminal included).

## Install

```sh
brew install chichou/tap/qr
```

## Build

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build
ctest --test-dir build --output-on-failure
```

Releases are published from tags named `qr-vMAJOR.MINOR.PATCH`, with prebuilt macOS universal and Linux x86_64 archives.
