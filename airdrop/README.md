# airdrop

Share local files and web URLs with Apple devices through AirDrop, from the command line.

An Objective-C rewrite of [vldmrkl/airdrop-cli](https://github.com/vldmrkl/airdrop-cli). It builds with the Xcode Command Line Tools alone.

## Install

```sh
brew install chichou/tap/airdrop
```

## Build

Requires macOS 10.13 or newer and the Xcode Command Line Tools.

```sh
make            # build/airdrop
make universal  # Apple silicon + Intel
make test
sudo make install
```

Releases are published from tags named `airdrop-vMAJOR.MINOR.PATCH`.
