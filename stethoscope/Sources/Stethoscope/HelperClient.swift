import Foundation
import Observation
import ServiceManagement
import StethoscopeShared

@MainActor
@Observable
final class HelperClient {
    enum State: Equatable {
        case notInstalled
        case needsApproval
        case enabled
        case unavailable(String)

        var label: String {
            switch self {
            case .notInstalled: return "Helper not installed"
            case .needsApproval: return "Waiting for approval in System Settings"
            case .enabled: return "Helper enabled"
            case .unavailable(let why): return why
            }
        }
    }

    private(set) var state: State = .notInstalled
    private let service = SMAppService.daemon(plistName: HelperConstants.plistName)
    private var connection: NSXPCConnection?

    init() { refreshState() }

    func refreshState() {
        switch service.status {
        case .enabled: state = .enabled
        case .requiresApproval: state = .needsApproval
        // A daemon that has never been registered reports .notFound, not .notRegistered.
        case .notRegistered, .notFound:
            let plist = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchDaemons/" + HelperConstants.plistName)
            state = FileManager.default.fileExists(atPath: plist.path)
                ? .notInstalled
                : .unavailable("The helper is missing from the app bundle. Build with scripts/build-app.sh.")
        @unknown default: state = .unavailable("Unknown helper state")
        }
    }

    func install() {
        do {
            try service.register()
        } catch {
            // Registering a daemon always needs the user's approval first; that surfaces as an error here.
            refreshState()
            if state == .needsApproval {
                SMAppService.openSystemSettingsLoginItems()
                return
            }
            state = .unavailable(error.localizedDescription)
            return
        }
        refreshState()
        if state == .needsApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func uninstall() {
        connection?.invalidate()
        connection = nil
        try? service.unregister()
        refreshState()
    }

    func openSettings() { SMAppService.openSystemSettingsLoginItems() }

    private func proxy(_ onError: @escaping (String) -> Void) -> StethoscopeHelperProtocol? {
        if connection == nil {
            let c = NSXPCConnection(machServiceName: HelperConstants.machService, options: .privileged)
            c.remoteObjectInterface = NSXPCInterface(with: StethoscopeHelperProtocol.self)
            c.invalidationHandler = { [weak self] in Task { @MainActor in self?.connection = nil } }
            c.resume()
            connection = c
        }
        return connection?.remoteObjectProxyWithErrorHandler { error in onError(error.localizedDescription) } as? StethoscopeHelperProtocol
    }

    func dumpBackgroundTasks() async -> Result<String, HelperError> {
        refreshState()
        guard state == .enabled else { return .failure(HelperError(state.label)) }
        return await withCheckedContinuation { cont in
            let once = Once(cont)
            proxy { once.resume(.failure(HelperError($0))) }?.dumpBackgroundTasks { out, err in
                if let out { once.resume(.success(out)) } else { once.resume(.failure(HelperError(err ?? "No output"))) }
            }
        }
    }

    func removeOrphanedLaunchItem(_ path: String) async -> Result<String, HelperError> {
        refreshState()
        guard state == .enabled else { return .failure(HelperError(state.label)) }
        return await withCheckedContinuation { cont in
            let once = Once(cont)
            proxy { once.resume(.failure(HelperError($0))) }?.removeOrphanedLaunchItem(path) { dest, err in
                if let dest { once.resume(.success(dest)) } else { once.resume(.failure(HelperError(err ?? "Unknown error"))) }
            }
        }
    }
}

struct HelperError: Error, LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// XPC can call both the reply and the error handler; resume the continuation only once.
private final class Once<T>: @unchecked Sendable {
    private var cont: CheckedContinuation<T, Never>?
    private let lock = NSLock()
    init(_ c: CheckedContinuation<T, Never>) { cont = c }
    func resume(_ value: T) {
        lock.lock(); let c = cont; cont = nil; lock.unlock()
        c?.resume(returning: value)
    }
}
