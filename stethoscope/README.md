# Stethoscope

A macOS app that shows how your Mac is wired: which app opens each URL scheme and file type, what runs at login, what loads into system processes, and which certificates, profiles and network overrides are in place.

![Stethoscope showing the App Store inspector with its URL schemes](images/screenshot.png)

## What it shows

- **Software**: applications with signature, team, architecture and location; app extensions
- **Associations**: URL schemes and file types with every claimant and the real default; your custom defaults
- **Startup**: login items, launch agents and daemons, plug-ins loaded by system processes, cron jobs and hooks
- **System**: installer packages, hand-trusted certificates, hosts/DNS/proxy/VPN settings, configuration profiles
- **Inspector**: entitlements, hardened runtime, notarization, download origin, embedded helpers and extensions

Insights on the Overview flag what System Settings does not tell you, such as unsigned URL handlers, hijacked Apple schemes, stale registrations and third-party trusted roots. Everything can be exported as JSON.

## Cleanup

Only what the scan can prove is orphaned, after confirmation:

- **Stale registrations** for bundles that are gone (private `_LSUnregisterURL`, falling back to `lsregister -u`)
- **Orphaned launch items** whose program is gone; items in `/Library` are moved to `/Library/Application Support/Stethoscope/Removed/`
- **Orphaned app data** in `~/Library`, moved to the Trash; containers need Full Disk Access

## Privileged helper

Background task records and removing items from `/Library` need root. Choose **Clean Up › Install Privileged Helper** and approve Stethoscope in **System Settings › General › Login Items**. The helper only reads the background task list and moves orphaned launchd plists, and accepts connections only from Stethoscope.

Stethoscope uses private API and is not sandboxed, so it is not meant for the Mac App Store.

## Build

Requires macOS 14+ and Xcode.

```sh
./scripts/build-app.sh
open build/Stethoscope.app
```

Set `CODESIGN_IDENTITY` to a Developer ID to pin the helper's connection check to your team.
