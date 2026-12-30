import AppKit
import Foundation

/// The "System Audio Recording" permission of a process tap. There is no public
/// API for it, so this loads the private TCC framework and falls back to
/// System Settings.
enum SystemAudioPermission {
    enum Status: Equatable {
        case authorized
        case denied
        case notDetermined
    }

    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let frameworkPath = "/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC"

    private typealias PreflightFn = @convention(c) (CFString, CFDictionary?) -> Int32
    private typealias RequestFn = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    private static let hasUsageDescription: Bool = {
        !((Bundle.main.object(forInfoDictionaryKey: "NSAudioCaptureUsageDescription") as? String) ?? "").isEmpty
    }()

    private static let symbols: (preflight: PreflightFn?, request: RequestFn?) = {
        guard hasUsageDescription,
              let handle = dlopen(frameworkPath, RTLD_NOW) else { return (nil, nil) }
        let preflight = dlsym(handle, "TCCAccessPreflight").map { unsafeBitCast($0, to: PreflightFn.self) }
        let request = dlsym(handle, "TCCAccessRequest").map { unsafeBitCast($0, to: RequestFn.self) }
        return (preflight, request)
    }()

    /// Only a clear yes counts, because a tap without permission mutes its app.
    static func status() -> Status {
        guard let preflight = symbols.preflight else { return .denied }
        switch preflight(service, nil) {
        case 0: return .authorized
        case 2: return .notDetermined
        default: return .denied
        }
    }

    /// Shows the alert of macOS. The completion runs on the main thread.
    static func request(_ completion: @escaping () -> Void) {
        guard let request = symbols.request else {
            if status() != .authorized { openSystemSettings() }
            completion()
            return
        }
        request(service, nil) { _ in
            DispatchQueue.main.async(execute: completion)
        }
    }

    static func openSystemSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
    }
}
