# Handlers

A native macOS app that lists every app the Launch Services database knows about, which URL schemes and file types each one claims, and which app actually opens them. Think Sysinternals, but for macOS handlers.

![Handlers showing app extensions grouped by app](images/screenshot.png)

## What it shows

- **Applications**: icon, name, bundle ID, version, path, Apple or third-party, code signature (platform, App Store, Developer ID, ad-hoc, unsigned), team ID, architecture and location
- **URL schemes**: every scheme, the default handler, every app that claims it, and the choice stored in your Launch Services preferences
- **File types**: content types, extensions, the default app, every claimant with its role and rank, and which apps export the type
- **App extensions**: every `.appex` from pluginkit with its extension point, containing app and enabled state
- **Default overrides**: the raw `LSHandlers` choices from `com.apple.launchservices.secure.plist`
- **Login items & agents**: every plist in `~/Library/LaunchAgents`, `/Library/LaunchAgents` and `/Library/LaunchDaemons`, with the app it belongs to, whether it is running, its signature, and whether its program still exists. With the privileged helper installed, it adds what System Settings records for each item: on/off state, last run, developer, and the Quick Look, Spotlight and Dock entries Settings does not show
- **Leftovers**: containers, group containers, caches, preferences, saved state, cookies and support files in `~/Library` named after apps that are no longer installed, grouped by app with their size
- **Per-app inspector**: entitlements, hardened runtime, sandbox, stapled notarization ticket, deep signature check, download origin (quarantine agent and source URL), registration date, embedded login items, privileged helpers, system extensions, XPC services, bundled frameworks, Services menu items and privacy prompts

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

Everything can be exported as JSON.

## Cleanup

- **Stale registrations**: unregister one entry from the inspector, several from the Applications table (filter **Missing**, select, **Unregister**), or all at once from **Clean Up › Unregister All Stale Registrations**. This uses the private `_LSUnregisterURL` call and falls back to `lsregister -u`.
- **Orphaned launch agents**: per-user agents whose program is gone are unloaded and moved to the Trash. Items in `/Library` go through the privileged helper, which moves them to `/Library/Application Support/Handlers/Removed/` instead of deleting them.
- **Leftovers**: select files or whole apps and move them to the Trash. Containers are protected by macOS privacy controls; moving them may need Full Disk Access.

Every action asks for confirmation first.

## Privileged helper

Reading the background task database (`sfltool dumpbtm`) and removing items from `/Library` need root. Handlers ships a small launchd daemon, registered with `SMAppService` the standard way: choose **Clean Up › Install Privileged Helper**, then approve Handlers in **System Settings › General › Login Items**. The helper only reads the background task list and moves orphaned launchd plists (whose program no longer exists) into a backup folder; it refuses anything else. It accepts connections only from Handlers. Development builds are ad-hoc signed, so the check pins the bundle identifier; set `CODESIGN_IDENTITY` to a Developer ID when building to pin the team as well. Uninstall it from the same menu.

## Build

Requires macOS 14+ and Xcode (Swift 6 toolchain).

```sh
./scripts/build-app.sh
open build/Handlers.app
```

## How it works

The app reads `lsregister -dump Bundle` for registered bundle paths, scans the standard application folders, and reads each bundle's `Info.plist` and code signature directly. Default handlers come from `NSWorkspace`, extension state from `pluginkit -mAv`. Nothing is written unless you click **Make Default**.

## Layout

- `Sources/HandlersCore`: scanner, parsers, code-signing checks, launchd and leftover scanners, insight rules
- `Sources/HandlersShared`: XPC protocol shared with the helper
- `Sources/HandlersHelper`: privileged helper daemon
- `Sources/Handlers`: SwiftUI app
- `Tests/HandlersCoreTests`: parser tests and a live scan
