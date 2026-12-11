# Stethoscope

A native macOS app that shows how your Mac is wired: every app Launch Services knows about, which URL schemes and file types each one claims and which app actually opens them, what starts at login, what plug-ins load into system processes, and which certificates, profiles and network overrides are in place.

![Stethoscope showing the App Store inspector with its URL schemes](images/screenshot.png)

## What it shows

The sidebar follows the questions you ask about a Mac:

**Software**
- **Applications**: icon, name, bundle ID, version, path, Apple or third-party, code signature (platform, App Store, Developer ID, ad-hoc, unsigned), team ID, architecture and location
- **Extensions**: every `.appex` from pluginkit with its extension point, containing app and enabled state

**Associations** (what opens what)
- **URL Schemes**: every scheme, the default handler, every app that claims it, and the choice stored in your Launch Services preferences. Type a URL in the inspector to send it to any claimant
- **File Types**: content types, extensions, the default app, every claimant with its role and rank, and which apps export the type
- **Custom Defaults**: the raw `LSHandlers` choices from `com.apple.launchservices.secure.plist`

**Startup** (what runs without asking)
- **Login Items**: apps, login items and plug-ins from the background task database, including the Quick Look, Spotlight and Dock entries System Settings does not show
- **Launch Agents** and **Launch Daemons**: every plist in `~/Library/LaunchAgents`, `/Library/LaunchAgents`, `/Library/LaunchDaemons` and inside app bundles, with the app it belongs to, whether it is running, its signature, and whether its program still exists. With the privileged helper installed, each row also shows its System Settings on/off state, last run and developer
- **Plug-ins**: bundles macOS loads into other processes from the `Library` folders: audio drivers and units, camera plug-ins, Spotlight importers, Quick Look generators, input methods, screen savers, settings panes, authorization and directory service plug-ins, kernel extensions, Services and fonts, with the process that loads each one and its signature
- **Scheduled & Hooks**: cron jobs, periodic scripts, login and logout hooks, Folder Actions, shell startup files and `/etc/paths.d` entries

**System**
- **Packages**: installer receipts from `pkgutil`, with the apps, bundles, launchd plists and tools each package installed, and whether they are still on disk
- **Certificates**: certificates with custom trust settings in your login keychain or the System keychain, such as development CAs and inspection proxies
- **Network**: `/etc/hosts` overrides, per-domain resolvers, DNS servers, proxies, VPN configurations and network system extensions
- **Profiles**: configuration profiles, device management enrollment and managed preferences

**Per-app inspector**: entitlements, hardened runtime, sandbox, stapled notarization ticket, deep signature check, download origin (quarantine agent and source URL), registration date, embedded login items, privileged helpers, system extensions, XPC services, bundled frameworks, Services menu items and privacy prompts.

## Insights

Things System Settings does not tell you:

- Unsigned or ad-hoc apps that can receive URLs or documents
- Registrations left behind by ejected disk images, deleted builds and translocated apps
- Apps registered from Downloads, `/Volumes` or temporary folders
- Default-app choices that point to apps that are no longer installed
- Apple schemes such as `http` or `mailto` now handled by a third-party app
- Schemes claimed by several third-party apps
- Catch-all handlers (`public.data`, `*`) and third-party apps exporting `public.*` or `com.apple.*` types
- Background agents that register URL schemes
- Bundled privileged helpers, system extensions, login items and launch agents
- Disabled extensions, Intel-only apps, and third-party apps without the hardened runtime
- Hand-trusted root certificates
- Third-party plug-ins running inside system processes, and unsigned plug-ins
- Commands run by cron, login hooks or Folder Actions
- Hosts, DNS and proxy overrides, and configuration profiles
- Installer receipts for software that has been removed

Everything can be exported as JSON.

## Cleanup

Stethoscope is an inspector, not a disk cleaner. Cleanup covers only things the scan can prove are broken: the bundle or program they point to no longer exists.

- **Stale Registrations**: Launch Services entries for bundles that are gone from disk. Select and unregister them, or use **Clean Up › Unregister All Stale Registrations**. This uses the private `_LSUnregisterURL` call and falls back to `lsregister -u`.
- **Orphaned Launch Items**: agents and daemons whose program is gone. Per-user agents are unloaded and moved to the Trash. Items in `/Library` go through the privileged helper, which moves them to `/Library/Application Support/Stethoscope/Removed/` instead of deleting them.
- **Orphaned App Data**: containers, caches, preferences, saved state and support files in `~/Library` named after apps that are no longer installed, grouped by app. Matching is by name, so review before moving anything to the Trash. Containers are protected by macOS; moving them needs Full Disk Access.

Every action asks for confirmation first.

Everything except the background task records works without root. Stethoscope does not use the app sandbox: it calls private Launch Services API and reads system folders, so it is not meant for the Mac App Store.

## Privileged helper

Reading the background task database (`sfltool dumpbtm`) and removing items from `/Library` need root. Stethoscope ships a small launchd daemon, registered with `SMAppService` the standard way: choose **Clean Up › Install Privileged Helper**, then approve Stethoscope in **System Settings › General › Login Items**. The helper only reads the background task list and moves orphaned launchd plists (whose program no longer exists) into a backup folder; it refuses anything else. It accepts connections only from Stethoscope. Development builds are ad-hoc signed, so the check pins the bundle identifier; set `CODESIGN_IDENTITY` to a Developer ID when building to pin the team as well. Uninstall it from the same menu.

## Build

Requires macOS 14+ and Xcode (Swift 6 toolchain).

```sh
./scripts/build-app.sh
open build/Stethoscope.app
```

## How it works

The app reads `lsregister -dump Bundle` for registered bundle paths, scans the standard application folders, and reads each bundle's `Info.plist` and code signature directly. Default handlers come from `NSWorkspace`, extension state from `pluginkit -mAv`. Nothing is written unless you click **Make Default**.

## Layout

- `Sources/StethoscopeCore`: scanner, parsers, code-signing checks, launchd and leftover scanners, insight rules
- `Sources/StethoscopeShared`: XPC protocol shared with the helper
- `Sources/StethoscopeHelper`: privileged helper daemon
- `Sources/Stethoscope`: SwiftUI app
- `Tests/StethoscopeCoreTests`: parser tests and a live scan
