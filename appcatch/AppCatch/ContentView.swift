import SwiftUI
import AppKit
import Combine
import CoreServices
import os.log
import ZIPFoundation

@main
struct AppCatchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("AppCatch") {
            ContentView()
        }
        .defaultSize(width: 560, height: 440)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }

        Settings {
            PreferencesView()
        }
    }
}

// MARK: - Menu Bar

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var stateObservation: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusBar()

        let watcher = AppCatchWatcher.shared
        stateObservation = Publishers.CombineLatest(watcher.$hasAccess, watcher.$isWatching)
            .sink { [weak self] _, _ in
                // @Published emits from willSet, so rebuild after both stored values settle.
                DispatchQueue.main.async {
                    self?.refreshMenu()
                }
            }

        watcher.bootstrap()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppCatchWatcher.shared.stopWatching()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppCatchWatcher.shared.isWatching
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.button?.image = NSImage(
            systemSymbolName: "iphone.gen3",
            accessibilityDescription: "AppCatch"
        )
        refreshMenu()
    }

    private func refreshMenu() {
        let watcher = AppCatchWatcher.shared
        let menu = NSMenu()

        if watcher.hasAccess {
            let watchItem = NSMenuItem(
                title: watcher.isWatching ? "Stop Watching" : "Start Watching",
                action: #selector(toggleWatching),
                keyEquivalent: ""
            )
            watchItem.target = self
            menu.addItem(watchItem)

            menu.addItem(.separator())

            let revealItem = NSMenuItem(
                title: "Show Copied IPAs in Finder",
                action: #selector(revealLocalCopies),
                keyEquivalent: ""
            )
            revealItem.target = self
            menu.addItem(revealItem)

            let openItem = NSMenuItem(
                title: "Open Window",
                action: #selector(showMainWindow),
                keyEquivalent: ""
            )
            openItem.target = self
            menu.addItem(openItem)
        } else {
            let accessItem = NSMenuItem(
                title: "Grant Configurator Access…",
                action: #selector(showMainWindow),
                keyEquivalent: ""
            )
            accessItem.target = self
            menu.addItem(accessItem)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(terminate), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    @objc private func toggleWatching() {
        AppCatchWatcher.shared.toggleWatching()
    }

    @objc private func revealLocalCopies() {
        AppCatchWatcher.shared.revealLocalCopies()
    }

    @objc private func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)

        if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            NSApp.sendAction(Selector(("newWindow:")), to: nil, from: nil)
        }
    }

    @objc private func terminate() {
        NSApplication.shared.terminate(nil)
    }
}

// MARK: - Configurator Access

enum ConfiguratorAccess {
    static let bookmarkKey = "configuratorGroupContainerBookmark"
    static let containerName = "K36BKF7T3D.group.com.apple.configurator"

    static var containerURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers", isDirectory: true)
            .appendingPathComponent(containerName, isDirectory: true)
    }

    static func isExpectedContainer(_ url: URL) -> Bool {
        normalized(url) == normalized(containerURL)
    }

    static func isDescendantOfExpectedContainer(_ url: URL) -> Bool {
        let expectedPath = normalized(containerURL)
        return normalized(url).hasPrefix(expectedPath + "/")
    }

    /// Resolves and briefly opens the stored security scope to prove that access still works.
    static func validatedURL() -> URL? {
        guard let url = resolveBookmark() else { return nil }
        guard url.startAccessingSecurityScopedResource() else {
            reset()
            return nil
        }
        defer { url.stopAccessingSecurityScopedResource() }

        guard (try? url.checkResourceIsReachable()) == true else {
            reset()
            return nil
        }
        return url
    }

    /// The caller owns the returned security scope and must stop accessing it.
    static func resolvedURLWithAccess() -> URL? {
        guard let url = resolveBookmark(), url.startAccessingSecurityScopedResource() else {
            reset()
            return nil
        }

        guard (try? url.checkResourceIsReachable()) == true else {
            url.stopAccessingSecurityScopedResource()
            reset()
            return nil
        }
        return url
    }

    static func saveBookmark(for url: URL) throws {
        guard isExpectedContainer(url) else {
            throw AccessError.wrongFolder
        }

        let data = try url.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    private static func resolveBookmark() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }

        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )

            guard !isStale, isExpectedContainer(url) else {
                reset()
                return nil
            }
            return url
        } catch {
            reset()
            return nil
        }
    }

    private static func normalized(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    enum AccessError: LocalizedError {
        case wrongFolder
        case bookmarkCouldNotBeValidated

        var errorDescription: String? {
            switch self {
            case .wrongFolder:
                return "Select the \(ConfiguratorAccess.containerName) folder."
            case .bookmarkCouldNotBeValidated:
                return "The selected folder could not be accessed. Please try again."
            }
        }
    }
}

// MARK: - IPA Metadata

struct IPAMetadata: Equatable, Sendable {
    let displayName: String
    let bundleIdentifier: String?
    let shortVersion: String?
    let buildVersion: String?
    let iconURL: URL?

    var versionDescription: String? {
        switch (shortVersion, buildVersion) {
        case let (shortVersion?, buildVersion?) where shortVersion != buildVersion:
            return "Version \(shortVersion) (\(buildVersion))"
        case let (shortVersion?, _):
            return "Version \(shortVersion)"
        case let (_, buildVersion?):
            return "Build \(buildVersion)"
        default:
            return nil
        }
    }
}

struct CopiedIPA: Identifiable, Equatable, Sendable {
    let url: URL
    let fileSize: Int64?
    let modificationDate: Date?
    var metadata: IPAMetadata?
    var hasLoadedMetadata: Bool

    var id: URL { url }

    init(url: URL, preserving previous: CopiedIPA? = nil) {
        self.url = url

        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        fileSize = values?.fileSize.map(Int64.init)
        modificationDate = values?.contentModificationDate

        let isSameFile = previous?.fileSize == fileSize
            && previous?.modificationDate == modificationDate
        metadata = isSameFile ? previous?.metadata : nil
        hasLoadedMetadata = isSameFile ? (previous?.hasLoadedMetadata ?? false) : false
    }

    var displayName: String {
        metadata?.displayName ?? url.deletingPathExtension().lastPathComponent
    }
}

private struct IPAMetadataExtraction: Sendable {
    let metadata: IPAMetadata?
    let errorDescription: String?
}

private enum IPAMetadataExtractor {
    nonisolated static func extract(from ipaURL: URL, iconCacheDirectory: URL) -> IPAMetadataExtraction {
        do {
            let archive = try Archive(url: ipaURL, accessMode: .read)
            let entries = archive.filter { $0.type == .file }.map(\.path)

            guard let infoPlistPath = entries
                .filter({ $0.hasPrefix("Payload/") && $0.hasSuffix(".app/Info.plist") })
                .min(by: { pathDepth($0) < pathDepth($1) }),
                  let infoPlistEntry = archive[infoPlistPath] else {
                throw ExtractionError.missingApplicationInfo
            }

            let infoData = try read(infoPlistEntry, from: archive)
            var propertyListFormat = PropertyListSerialization.PropertyListFormat.binary
            guard let info = try PropertyListSerialization.propertyList(
                from: infoData,
                options: [],
                format: &propertyListFormat
            ) as? [String: Any] else {
                throw ExtractionError.invalidApplicationInfo
            }

            let bundleIdentifier = stringValue(info["CFBundleIdentifier"])
            let shortVersion = stringValue(info["CFBundleShortVersionString"])
            let buildVersion = stringValue(info["CFBundleVersion"])
            let displayName = stringValue(info["CFBundleDisplayName"])
                ?? stringValue(info["CFBundleName"])
                ?? bundleIdentifier?.split(separator: ".").last.map(String.init)
                ?? ipaURL.deletingPathExtension().lastPathComponent

            let appRoot = String(infoPlistPath.dropLast("Info.plist".count))
            let iconURL = try extractIcon(
                from: archive,
                entries: entries,
                appRoot: appRoot,
                info: info,
                bundleIdentifier: bundleIdentifier,
                shortVersion: shortVersion,
                buildVersion: buildVersion,
                cacheDirectory: iconCacheDirectory
            )

            return IPAMetadataExtraction(
                metadata: IPAMetadata(
                    displayName: displayName,
                    bundleIdentifier: bundleIdentifier,
                    shortVersion: shortVersion,
                    buildVersion: buildVersion,
                    iconURL: iconURL
                ),
                errorDescription: nil
            )
        } catch {
            return IPAMetadataExtraction(metadata: nil, errorDescription: error.localizedDescription)
        }
    }

    nonisolated private static func extractIcon(
        from archive: Archive,
        entries: [String],
        appRoot: String,
        info: [String: Any],
        bundleIdentifier: String?,
        shortVersion: String?,
        buildVersion: String?,
        cacheDirectory: URL
    ) throws -> URL? {
        let rootPNGs = entries.filter { entry in
            guard entry.hasPrefix(appRoot), entry.lowercased().hasSuffix(".png") else { return false }
            let relativePath = String(entry.dropFirst(appRoot.count))
            return !relativePath.contains("/")
        }

        let requestedNames = requestedIconNames(from: info)
        guard let iconEntry = rootPNGs
            .map({ ($0, iconScore(for: $0, requestedNames: requestedNames)) })
            .filter({ $0.1 > 0 })
            .max(by: { $0.1 < $1.1 })?.0 else {
            return nil
        }

        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        let cacheIdentity = [
            bundleIdentifier,
            shortVersion,
            buildVersion,
            URL(fileURLWithPath: iconEntry).lastPathComponent
        ]
        .compactMap { $0 }
        .joined(separator: "-")

        let cacheName = safeFileName(cacheIdentity)
        let cachedIconURL = cacheDirectory
            .appendingPathComponent(cacheName)
            .appendingPathExtension("png")

        if FileManager.default.fileExists(atPath: cachedIconURL.path) {
            return cachedIconURL
        }

        guard let entry = archive[iconEntry] else { return nil }
        let iconData = try read(entry, from: archive)
        guard !iconData.isEmpty else { return nil }
        try iconData.write(to: cachedIconURL, options: .atomic)
        return cachedIconURL
    }

    nonisolated private static func requestedIconNames(from info: [String: Any]) -> [String] {
        var names: [String] = []

        func appendIconDictionary(_ value: Any?) {
            guard let iconDictionary = value as? [String: Any],
                  let primaryIcon = iconDictionary["CFBundlePrimaryIcon"] as? [String: Any] else { return }

            if let files = primaryIcon["CFBundleIconFiles"] as? [String] {
                names.append(contentsOf: files)
            }
            if let name = primaryIcon["CFBundleIconName"] as? String {
                names.append(name)
            }
        }

        appendIconDictionary(info["CFBundleIcons"])
        appendIconDictionary(info["CFBundleIcons~ipad"])

        if let files = info["CFBundleIconFiles"] as? [String] {
            names.append(contentsOf: files)
        }
        if let file = info["CFBundleIconFile"] as? String {
            names.append(file)
        }

        return names.map {
            URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent.lowercased()
        }
    }

    nonisolated private static func iconScore(for entry: String, requestedNames: [String]) -> Int {
        let fileName = URL(fileURLWithPath: entry).deletingPathExtension().lastPathComponent.lowercased()
        var score = 0

        for requestedName in requestedNames {
            if fileName == requestedName {
                score = max(score, 10_000)
            } else if fileName.hasPrefix(requestedName) {
                score = max(score, 8_000)
            }
        }

        if fileName.contains("appicon") {
            score = max(score, 5_000)
        } else if fileName.contains("icon") {
            score = max(score, 2_000)
        }

        guard score > 0 else { return 0 }

        if fileName.contains("@3x") {
            score += 300
        } else if fileName.contains("@2x") {
            score += 200
        }

        let largestNumber = fileName
            .split(whereSeparator: { !$0.isNumber })
            .compactMap { Int($0) }
            .max() ?? 0
        score += min(largestNumber, 512)

        if fileName.contains("~ipad") {
            score -= 25
        }
        return score
    }

    nonisolated private static func read(_ entry: Entry, from archive: Archive) throws -> Data {
        var data = Data()
        let checksum = try archive.extract(entry) { data.append($0) }
        guard checksum == entry.checksum else {
            throw ExtractionError.invalidChecksum
        }
        return data
    }

    nonisolated private static func stringValue(_ value: Any?) -> String? {
        switch value {
        case let value as String where !value.isEmpty:
            return value
        case let value as NSNumber:
            return value.stringValue
        default:
            return nil
        }
    }

    nonisolated private static func pathDepth(_ path: String) -> Int {
        path.reduce(into: 0) { count, character in
            if character == "/" { count += 1 }
        }
    }

    nonisolated private static func safeFileName(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return value.unicodeScalars.map { scalar in
            allowed.contains(scalar) ? String(scalar) : "_"
        }.joined()
    }

    private enum ExtractionError: LocalizedError {
        case missingApplicationInfo
        case invalidApplicationInfo
        case invalidChecksum

        var errorDescription: String? {
            switch self {
            case .missingApplicationInfo:
                return "The IPA does not contain an application Info.plist."
            case .invalidApplicationInfo:
                return "The application Info.plist could not be decoded."
            case .invalidChecksum:
                return "The IPA archive contains an entry with an invalid checksum."
            }
        }
    }
}

// MARK: - AppCatch Watcher

@MainActor
final class AppCatchWatcher: ObservableObject {
    static let shared = AppCatchWatcher()

    private static let outputDirectoryKey = "outputDirectoryPath"

    private static var defaultOutputDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CopiedIPAs", isDirectory: true)
    }

    @Published private(set) var hasCheckedAccess = false
    @Published private(set) var hasAccess = false
    @Published private(set) var isWatching = false
    @Published private(set) var copiedFiles: [CopiedIPA] = []
    @Published private(set) var lastError: String?
    @Published private(set) var outputDirectory: URL

    private let fileManager = FileManager.default
    private static let copyQueue = DispatchQueue(label: "devplaceholder.appcatch.copy", qos: .utility)

#if DEBUG
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "AppCatch",
        category: "AppCatchWatcher"
    )
#endif

    private var destinationDirectory: URL { outputDirectory }

    private var metadataIconCacheDirectory: URL {
        fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("IPAMetadataIcons", isDirectory: true)
    }

    private var didBootstrap = false
    private var stream: FSEventStreamRef?
    private var watchedSourceDirectory: URL?
    private var resolvedAccessURL: URL?
    private var pendingScan: DispatchWorkItem?
    private var inProgressCopies: Set<String> = []
    private var metadataTasks: [URL: Task<Void, Never>] = [:]

    private init() {
        if let storedPath = UserDefaults.standard.string(forKey: Self.outputDirectoryKey) {
            outputDirectory = URL(fileURLWithPath: storedPath, isDirectory: true).standardizedFileURL
        } else {
            outputDirectory = Self.defaultOutputDirectory
        }

        ensureDestinationExists()
        refreshCopiedFiles()
    }

    var isUsingDefaultOutputDirectory: Bool {
        outputDirectory.standardizedFileURL == Self.defaultOutputDirectory.standardizedFileURL
    }

    func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true

        hasAccess = ConfiguratorAccess.validatedURL() != nil
        hasCheckedAccess = true
        debugLog("Configurator access at launch: \(hasAccess ? "valid" : "missing")")

        if hasAccess {
            startWatching()
        }
    }

    func grantAccess(to url: URL) throws {
        try ConfiguratorAccess.saveBookmark(for: url)
        guard ConfiguratorAccess.validatedURL() != nil else {
            throw ConfiguratorAccess.AccessError.bookmarkCouldNotBeValidated
        }

        hasAccess = true
        lastError = nil
        startWatching()
    }

    func toggleWatching() {
        isWatching ? stopWatching() : startWatching()
    }

    func startWatching() {
        guard hasAccess, !isWatching else { return }

        guard let baseURL = ConfiguratorAccess.resolvedURLWithAccess() else {
            hasAccess = false
            lastError = "Access to the Apple Configurator folder has expired. Grant access again."
            debugLog("Could not resolve the Configurator security-scoped bookmark")
            return
        }

        resolvedAccessURL = baseURL
        watchedSourceDirectory = baseURL
            .appendingPathComponent("Library/Caches/Assets/TemporaryItems/MobileApps", isDirectory: true)

        ensureDestinationExists()
        scanWatchedDirectory(reason: "initial scan")

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        // Watch the accessible container root so watching can begin even before Configurator
        // creates its temporary MobileApps directory.
        stream = FSEventStreamCreate(
            nil,
            AppCatchWatcher.fsEventCallback,
            &context,
            [baseURL.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5,
            FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
            )
        )

        guard let stream else {
            lastError = "Could not start watching the Apple Configurator folder."
            stopAccessingContainer()
            debugLog("FSEventStreamCreate failed")
            return
        }

        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
            stopAccessingContainer()
            lastError = "Could not start watching the Apple Configurator folder."
            debugLog("FSEventStreamStart failed")
            return
        }

        isWatching = true
        lastError = nil
        debugLog("Watching \(baseURL.path)")
    }

    func stopWatching() {
        pendingScan?.cancel()
        pendingScan = nil

        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }

        stream = nil
        watchedSourceDirectory = nil
        isWatching = false
        stopAccessingContainer()
        debugLog("Watcher stopped")
    }

    func refreshCopiedFiles() {
        ensureDestinationExists()

        do {
            let previousFiles = Dictionary(uniqueKeysWithValues: copiedFiles.map { ($0.url, $0) })
            let urls = try fileManager.contentsOfDirectory(
                at: destinationDirectory,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )
            .filter { $0.pathExtension.localizedCaseInsensitiveCompare("ipa") == .orderedSame }
            .sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }

            copiedFiles = urls.map { url in
                CopiedIPA(url: url, preserving: previousFiles[url])
            }
            loadMissingMetadata()
            debugLog("Found \(copiedFiles.count) local IPA(s)")
        } catch {
            setError("Could not list copied IPAs", error: error)
        }
    }

    private func loadMissingMetadata() {
        let currentURLs = Set(copiedFiles.map(\.url))
        let staleURLs = metadataTasks.keys.filter { !currentURLs.contains($0) }
        for url in staleURLs {
            metadataTasks[url]?.cancel()
            metadataTasks[url] = nil
        }

        for file in copiedFiles where !file.hasLoadedMetadata && metadataTasks[file.url] == nil {
            let url = file.url
            let fileSize = file.fileSize
            let modificationDate = file.modificationDate
            let cacheDirectory = metadataIconCacheDirectory

            metadataTasks[url] = Task { [weak self] in
                let extraction = await Task.detached(priority: .utility) {
                    IPAMetadataExtractor.extract(from: url, iconCacheDirectory: cacheDirectory)
                }.value

                guard let self, !Task.isCancelled else { return }
                self.metadataTasks[url] = nil

                guard let index = self.copiedFiles.firstIndex(where: { $0.url == url }),
                      self.copiedFiles[index].fileSize == fileSize,
                      self.copiedFiles[index].modificationDate == modificationDate else { return }

                var updatedFiles = self.copiedFiles
                updatedFiles[index].metadata = extraction.metadata
                updatedFiles[index].hasLoadedMetadata = true
                self.copiedFiles = updatedFiles

                if let metadata = extraction.metadata {
                    self.debugLog("Read IPA metadata for \(url.lastPathComponent): \(metadata.bundleIdentifier ?? "unknown bundle")")
                } else if let errorDescription = extraction.errorDescription {
                    self.debugLog("Could not read IPA metadata for \(url.lastPathComponent): \(errorDescription)")
                }
            }
        }
    }

    func revealLocalCopies() {
        ensureDestinationExists()
        // NSWorkspace uses Launch Services and does not require Apple Events/TCC automation.
        guard NSWorkspace.shared.open(destinationDirectory) else {
            lastError = "Could not open the copied IPA folder in Finder."
            return
        }
        debugLog("Opened \(destinationDirectory.path) in Finder")
    }

    func setOutputDirectory(_ url: URL) throws {
        let directory = url.standardizedFileURL
        var isDirectory: ObjCBool = false

        guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw OutputDirectoryError.notDirectory
        }
        guard fileManager.isWritableFile(atPath: directory.path) else {
            throw OutputDirectoryError.notWritable
        }

        UserDefaults.standard.set(directory.path, forKey: Self.outputDirectoryKey)
        outputDirectory = directory
        lastError = nil
        refreshCopiedFiles()
        debugLog("Output directory changed to \(directory.path)")
    }

    func resetOutputDirectory() {
        UserDefaults.standard.removeObject(forKey: Self.outputDirectoryKey)
        outputDirectory = Self.defaultOutputDirectory
        lastError = nil
        refreshCopiedFiles()
        debugLog("Output directory reset to \(outputDirectory.path)")
    }

    func launchAppleConfigurator() {
        guard let applicationURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.apple.configurator.ui"
        ) else {
            lastError = "Apple Configurator is not installed."
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { [weak self] _, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let error {
                    self.setError("Could not open Apple Configurator", error: error)
                } else {
                    self.lastError = nil
                    self.debugLog("Opened Apple Configurator")
                }
            }
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func moveToTrash(_ url: URL) {
        NSWorkspace.shared.recycle([url]) { [weak self] _, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let error {
                    self.setError("Could not move \(url.lastPathComponent) to the Trash", error: error)
                } else {
                    self.refreshCopiedFiles()
                    self.debugLog("Moved \(url.lastPathComponent) to the Trash")
                }
            }
        }
    }

    func saveCopy(of url: URL) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.canCreateDirectories = true

        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .OK, let destination = panel.url else { return }

            do {
                if self.fileManager.fileExists(atPath: destination.path) {
                    try self.fileManager.removeItem(at: destination)
                }
                try self.fileManager.copyItem(at: url, to: destination)
                self.lastError = nil
                self.debugLog("Saved a copy to \(destination.path)")
            } catch {
                self.setError("Could not save a copy of \(url.lastPathComponent)", error: error)
            }
        }

        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(panel.runModal())
        }
    }

    func dismissError() {
        lastError = nil
    }

    private func ensureDestinationExists() {
        do {
            try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        } catch {
            setError("Could not create the local IPA folder", error: error)
        }
    }

    private func stopAccessingContainer() {
        resolvedAccessURL?.stopAccessingSecurityScopedResource()
        resolvedAccessURL = nil
    }

    private static let fsEventCallback: FSEventStreamCallback = {
        _, info, eventCount, eventPaths, _, _ in
        guard let info else { return }
        let watcher = Unmanaged<AppCatchWatcher>.fromOpaque(info).takeUnretainedValue()

        let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
        var reportedIPAs: [String] = []

        for index in 0..<Int(eventCount) {
            guard let rawPath = CFArrayGetValueAtIndex(paths, index) else { continue }
            let path = Unmanaged<CFString>.fromOpaque(rawPath).takeUnretainedValue() as String
            if isIPAFile(URL(fileURLWithPath: path)) {
                reportedIPAs.append(path)
            }
        }

        Task { @MainActor in
            watcher.copyReportedIPAs(reportedIPAs)
            watcher.scheduleScan()
        }
    }

    private func scheduleScan() {
        pendingScan?.cancel()

        let work = DispatchWorkItem { [weak self] in
            self?.scanWatchedDirectory(reason: "file system change")
        }
        pendingScan = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: work)
    }

    private func copyReportedIPAs(_ paths: [String]) {
        for path in paths {
            copyFileToDestination(URL(fileURLWithPath: path))
        }
    }

    private func scanWatchedDirectory(reason: String) {
        guard let sourceDirectory = watchedSourceDirectory,
              fileManager.fileExists(atPath: sourceDirectory.path),
              let enumerator = fileManager.enumerator(
                at: sourceDirectory,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            debugLog("MobileApps directory is not present yet (\(reason))")
            return
        }

        var count = 0
        for case let url as URL in enumerator where Self.isIPAFile(url) {
            count += 1
            copyFileToDestination(url)
        }
        debugLog("Scanned \(count) IPA(s) after \(reason)")
    }

    private static func isIPAFile(_ url: URL) -> Bool {
        // Configurator cache names are not reliable file types. Only consider regular,
        // complete app archives; directories, metadata and partial downloads are normal.
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let archive = try? Archive(url: url, accessMode: .read, pathEncoding: nil) else { return false }

        return archive.contains { entry in
            let components = entry.path.split(separator: "/")
            return entry.type == .file && components.count == 3
                && components[0] == "Payload" && components[1].hasSuffix(".app")
                && components[2] == "Info.plist"
        }
    }

    private func copyFileToDestination(_ sourceURL: URL) {
        let outputDirectory = destinationDirectory
        let name = Self.destinationName(for: sourceURL)
        let destinationURL = outputDirectory.appendingPathComponent(name)
        let stagingDirectory = outputDirectory.appendingPathComponent(".staging", isDirectory: true)

        guard !inProgressCopies.contains(name),
              !fileManager.fileExists(atPath: destinationURL.path) else { return }

        inProgressCopies.insert(name)
        AppCatchWatcher.copyQueue.async { [weak self] in
            let result = AppCatchWatcher.performCopy(
                source: sourceURL,
                stagingDirectory: stagingDirectory,
                destinationDirectory: outputDirectory
            )

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.inProgressCopies.remove(name)

                switch result {
                case .success(let copiedURL):
                    self.refreshCopiedFiles()
                    self.debugLog("Copied \(copiedURL.lastPathComponent)")
                case .failure(let error):
                    self.setError("Could not copy \(name)", error: error)
                }
            }
        }
    }

    nonisolated private static func performCopy(
        source: URL,
        stagingDirectory: URL,
        destinationDirectory: URL
    ) -> Result<URL, Error> {
        let fileManager = FileManager.default
        let stagedURL = stagingDirectory.appendingPathComponent(UUID().uuidString)

        do {
            try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)

            do {
                try fileManager.copyItem(at: source, to: stagedURL)
                try validateZIP(at: stagedURL)

                let destinationURL = destinationDirectory.appendingPathComponent(destinationName(for: source))
                try fileManager.moveItem(at: stagedURL, to: destinationURL)
                return .success(destinationURL)
            } catch {
                try? fileManager.removeItem(at: stagedURL)
                throw error
            }
        } catch {
            return .failure(error)
        }
    }

    nonisolated private static func destinationName(for source: URL) -> String {
        source.pathExtension.lowercased() == "ipa"
            ? source.lastPathComponent : source.lastPathComponent + ".ipa"
    }

    nonisolated private static func validateZIP(at url: URL) throws {
        let fileHandle = try FileHandle(forReadingFrom: url)
        defer { try? fileHandle.close() }

        let localHeaderSignature = Data([0x50, 0x4b, 0x03, 0x04])
        guard try fileHandle.read(upToCount: 4) == localHeaderSignature else {
            throw CopyError.notZIP
        }

        let fileSize = try fileHandle.seekToEnd()
        let tailLength = min(fileSize, 65_557)
        guard tailLength >= 22 else { throw CopyError.invalidZIP }

        try fileHandle.seek(toOffset: fileSize - tailLength)
        guard let tail = try fileHandle.readToEnd() else { throw CopyError.invalidZIP }

        let endSignature: [UInt8] = [0x50, 0x4b, 0x05, 0x06]
        var hasValidEndRecord = false

        for offset in stride(from: tail.count - 22, through: 0, by: -1) {
            let index = tail.index(tail.startIndex, offsetBy: offset)
            guard tail[index...].prefix(4).elementsEqual(endSignature) else { continue }

            let commentIndex = tail.index(index, offsetBy: 20)
            let commentLength = Int(tail[commentIndex]) | (Int(tail[commentIndex + 1]) << 8)
            if offset + 22 + commentLength == tail.count {
                hasValidEndRecord = true
                break
            }
        }

        guard hasValidEndRecord else { throw CopyError.invalidZIP }
    }

    private enum CopyError: LocalizedError {
        case notZIP
        case invalidZIP

        var errorDescription: String? {
            switch self {
            case .notZIP:
                return "The copied file is not a ZIP archive."
            case .invalidZIP:
                return "The copied ZIP archive is incomplete or invalid."
            }
        }
    }

    private func setError(_ message: String, error: Error) {
        lastError = "\(message): \(error.localizedDescription)"
        debugLog(lastError ?? message)
    }

    private func debugLog(_ message: String) {
#if DEBUG
        logger.debug("\(message, privacy: .public)")
#endif
    }

    private enum OutputDirectoryError: LocalizedError {
        case notDirectory
        case notWritable

        var errorDescription: String? {
            switch self {
            case .notDirectory:
                return "Choose a folder for copied IPAs."
            case .notWritable:
                return "AppCatch cannot write to the selected folder."
            }
        }
    }
}

// MARK: - Main Window

private enum IPASortOption: String, CaseIterable, Identifiable {
    case nameAscending
    case nameDescending
    case sizeAscending
    case sizeDescending

    var id: Self { self }

    var isNameSort: Bool {
        switch self {
        case .nameAscending, .nameDescending:
            return true
        case .sizeAscending, .sizeDescending:
            return false
        }
    }

    var isSizeSort: Bool {
        !isNameSort
    }

    var indicatorSystemImage: String {
        switch self {
        case .nameAscending, .sizeAscending:
            return "chevron.up"
        case .nameDescending, .sizeDescending:
            return "chevron.down"
        }
    }
}

private struct PreferencesView: View {
    @StateObject private var watcher = AppCatchWatcher.shared
    @State private var selectionError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Output")
                .font(.headline)

            Text("Choose where AppCatch saves IPAs copied from Apple Configurator.")
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Image(systemName: "folder")
                    .font(.title2)
                    .foregroundStyle(.secondary)

                Text(watcher.outputDirectory.path)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button("Choose…", action: chooseOutputDirectory)
            }

            if let selectionError {
                Text(selectionError)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Reset to Default") {
                    watcher.resetOutputDirectory()
                    selectionError = nil
                }
                .disabled(watcher.isUsingDefaultOutputDirectory)
            }
        }
        .padding(20)
        .frame(width: 500)
    }

    private func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = watcher.outputDirectory
        panel.prompt = "Choose"
        panel.message = "Choose where AppCatch should save copied IPAs."

        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }

            do {
                try watcher.setOutputDirectory(url)
                selectionError = nil
            } catch {
                selectionError = error.localizedDescription
            }
        }

        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(panel.runModal())
        }
    }
}

struct ContentView: View {
    @StateObject private var watcher = AppCatchWatcher.shared
    @State private var selectedFile: URL?
    @State private var accessStatus: String?
    @State private var searchText = ""
    @State private var sortOption: IPASortOption = .nameAscending

    var body: some View {
        Group {
            if !watcher.hasCheckedAccess {
                ProgressView("Checking Apple Configurator access…")
            } else if watcher.hasAccess {
                libraryView
            } else {
                accessView
            }
        }
        .frame(minWidth: 520, minHeight: 440)
        .task {
            watcher.bootstrap()
        }
    }

    private var libraryView: some View {
        VStack(spacing: 0) {
            if let error = watcher.lastError {
                ErrorBanner(message: error, dismiss: watcher.dismissError)
            }

            if !watcher.copiedFiles.isEmpty {
                ipaTableHeader
                Divider()
            }

            List(displayedCopiedFiles, id: \.url, selection: $selectedFile) { file in
                IPAFileRow(file: file)
                    .tag(file.url)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        watcher.revealInFinder(file.url)
                    }
                    .contextMenu {
                        Button("Reveal in Finder") {
                            watcher.revealInFinder(file.url)
                        }

                        Button("Save a Copy…") {
                            watcher.saveCopy(of: file.url)
                        }

                        Divider()

                        Button("Move to Trash", role: .destructive) {
                            watcher.moveToTrash(file.url)
                            if selectedFile == file.url {
                                selectedFile = nil
                            }
                        }
                    }
                    .onDrag {
                        NSItemProvider(object: file.url as NSURL)
                    }
            }
            .listStyle(.inset)
            .overlay {
                if watcher.copiedFiles.isEmpty {
                    VStack(spacing: 12) {
                        ContentUnavailableView(
                            "No Copied IPAs",
                            systemImage: "shippingbox",
                            description: Text("New IPAs from Apple Configurator will appear here automatically.")
                        )

                        Button("Open Apple Configurator") {
                            watcher.launchAppleConfigurator()
                        }
                        .buttonStyle(.link)
                    }
                } else if filteredCopiedFiles.isEmpty {
                    ContentUnavailableView.search(text: trimmedSearchText)
                }
            }
            .onDeleteCommand {
                guard let selectedFile else { return }
                watcher.moveToTrash(selectedFile)
                self.selectedFile = nil
            }

            Divider()
            libraryStatusBar
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    watcher.toggleWatching()
                } label: {
                    Label(
                        watcher.isWatching ? "Stop Watching" : "Start Watching",
                        systemImage: watcher.isWatching ? "stop.fill" : "play.fill"
                    )
                }

                Button {
                    watcher.revealLocalCopies()
                } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
            }
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search IPAs")
    }

    private var ipaTableHeader: some View {
        HStack(spacing: 12) {
            Color.clear
                .frame(width: 48, height: 1)

            Button(action: toggleNameSort) {
                headerLabel("Name", isActive: sortOption.isNameSort)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help("Sort by name")

            Text("Modified")
                .frame(width: 112, alignment: .trailing)
                .foregroundStyle(.secondary)

            Button(action: toggleSizeSort) {
                headerLabel("Size", isActive: sortOption.isSizeSort)
            }
            .buttonStyle(.plain)
            .frame(width: 72, alignment: .trailing)
            .help("Sort by size")
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func headerLabel(_ title: String, isActive: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Image(systemName: sortOption.indicatorSystemImage)
                .font(.caption2.weight(.bold))
                .opacity(isActive ? 1 : 0)
        }
        .foregroundStyle(isActive ? Color.primary : Color.secondary)
    }

    private func toggleNameSort() {
        sortOption = sortOption == .nameAscending ? .nameDescending : .nameAscending
    }

    private func toggleSizeSort() {
        sortOption = sortOption == .sizeAscending ? .sizeDescending : .sizeAscending
    }

    private var trimmedSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredCopiedFiles: [CopiedIPA] {
        let terms = trimmedSearchText
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)

        guard !terms.isEmpty else { return watcher.copiedFiles }

        return watcher.copiedFiles.filter { file in
            let searchableValues = [
                file.displayName,
                file.url.lastPathComponent,
                file.metadata?.bundleIdentifier,
                file.metadata?.shortVersion,
                file.metadata?.buildVersion,
                file.metadata?.versionDescription
            ]
            .compactMap { $0 }

            return terms.allSatisfy { term in
                searchableValues.contains { value in
                    value.localizedCaseInsensitiveContains(term)
                }
            }
        }
    }

    private var displayedCopiedFiles: [CopiedIPA] {
        filteredCopiedFiles.sorted { lhs, rhs in
            switch sortOption {
            case .nameAscending:
                return compareNames(lhs, rhs) == .orderedAscending
            case .nameDescending:
                return compareNames(lhs, rhs) == .orderedDescending
            case .sizeAscending:
                return compareSizes(lhs, rhs, ascending: true)
            case .sizeDescending:
                return compareSizes(lhs, rhs, ascending: false)
            }
        }
    }

    private func compareNames(_ lhs: CopiedIPA, _ rhs: CopiedIPA) -> ComparisonResult {
        let nameComparison = lhs.displayName.localizedStandardCompare(rhs.displayName)
        if nameComparison != .orderedSame { return nameComparison }
        return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent)
    }

    private func compareSizes(_ lhs: CopiedIPA, _ rhs: CopiedIPA, ascending: Bool) -> Bool {
        let lhsSize = lhs.fileSize ?? (ascending ? Int64.max : Int64.min)
        let rhsSize = rhs.fileSize ?? (ascending ? Int64.max : Int64.min)

        guard lhsSize != rhsSize else {
            return compareNames(lhs, rhs) == .orderedAscending
        }

        return ascending ? lhsSize < rhsSize : lhsSize > rhsSize
    }

    private var isFiltering: Bool {
        !trimmedSearchText.isEmpty
    }

    private var statusItemCountText: String {
        guard isFiltering else { return itemCountText(for: watcher.copiedFiles.count) }
        return "\(itemCountText(for: filteredCopiedFiles.count)) of \(itemCountText(for: watcher.copiedFiles.count))"
    }

    private func itemCountText(for count: Int) -> String {
        "\(count) \(count == 1 ? "item" : "items")"
    }

    private var libraryStatusBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(watcher.isWatching ? Color.green : Color.secondary)
                .frame(width: 8, height: 8)

            Text(watcher.isWatching ? "Watching for new IPAs" : "Watching is paused")
                .foregroundStyle(.secondary)

            Spacer()

            Text(statusItemCountText)
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var accessView: some View {
        VStack(spacing: 18) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(.tint)

            VStack(spacing: 8) {
                Text("Allow Apple Configurator Access")
                    .font(.title2.weight(.semibold))

                Text("AppCatch needs read access to Apple Configurator’s group container before it can watch for IPAs.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            VStack(spacing: 4) {
                Text("Select this folder:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(ConfiguratorAccess.containerName)
                    .font(.system(.body, design: .monospaced).weight(.medium))
                    .textSelection(.enabled)
            }

            Button("Choose Folder…", action: requestAccess)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

            if let accessStatus {
                Text(accessStatus)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
        }
        .padding(40)
    }

    private func requestAccess() {
        let panel = NSOpenPanel()
        let panelDelegate = ConfiguratorOpenPanelDelegate()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.delegate = panelDelegate
        panel.prompt = "Allow Access"
        panel.message = "Select \(ConfiguratorAccess.containerName)."
        panel.directoryURL = ConfiguratorAccess.containerURL

        let completion: (NSApplication.ModalResponse) -> Void = { [panelDelegate] response in
            // NSOpenPanel's delegate is weak; keep this delegate alive through dismissal.
            _ = panelDelegate
            guard response == .OK, let url = panel.url else { return }

            do {
                try watcher.grantAccess(to: url)
                accessStatus = nil
            } catch {
                accessStatus = error.localizedDescription
            }
        }

        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(panel.runModal())
        }
    }
}

private final class ConfiguratorOpenPanelDelegate: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        // The panel opens inside the requested container. Disable its children so
        // macOS cannot implicitly select one of them instead of the container itself.
        !ConfiguratorAccess.isDescendantOfExpectedContainer(url)
    }
}

private struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(message)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .font(.callout)
        .foregroundStyle(.red)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.1))
    }
}

private struct IPAFileRow: View {
    let file: CopiedIPA

    var body: some View {
        HStack(spacing: 12) {
            IPAAppIcon(iconURL: file.metadata?.iconURL)

            VStack(alignment: .leading, spacing: 3) {
                Text(file.displayName)
                    .fontWeight(.medium)
                    .lineLimit(1)

                if let metadata = file.metadata {
                    HStack(spacing: 6) {
                        if let bundleIdentifier = metadata.bundleIdentifier {
                            Text(bundleIdentifier)
                                .textSelection(.enabled)
                        }

                        if metadata.bundleIdentifier != nil, metadata.versionDescription != nil {
                            Text("•")
                        }

                        if let versionDescription = metadata.versionDescription {
                            Text(versionDescription)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                } else if !file.hasLoadedMetadata {
                    Text("Reading app metadata…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(file.url.lastPathComponent)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 24)

            if let date = file.modificationDate {
                Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 112, alignment: .trailing)
            }

            if let size = file.fileSize {
                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 72, alignment: .trailing)
            }
        }
        .padding(.vertical, 7)
        .help(file.url.path)
    }
}

private struct IPAAppIcon: View {
    let iconURL: URL?

    private var image: NSImage? {
        iconURL.flatMap(NSImage.init(contentsOf:))
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.accentColor.opacity(0.12))
                    Image(systemName: "app.dashed")
                        .font(.title2)
                        .foregroundStyle(.tint)
                }
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

#Preview {
    ContentView()
}
