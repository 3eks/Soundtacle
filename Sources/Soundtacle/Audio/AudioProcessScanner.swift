import AppKit
import CoreAudio
import Foundation

/// The app a helper process works for. The function is private, hence the
/// lookup. Without it helpers appear under their own name.
private let responsibleProcess: (@convention(c) (pid_t) -> pid_t)? = {
    let everywhere = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
    return dlsym(everywhere, "responsibility_get_pid_responsible_for_pid").map {
        unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self)
    }
}()

/// An app or command-line tool that Core Audio knows.
struct AudioApp: Identifiable, Equatable {
    /// Bundle identifier or `proc:<name>`. Key of the saved settings.
    let id: String
    let name: String
    let bundleID: String?
    let icon: NSImage
    let processObjectIDs: [AudioObjectID]
    let playingProcessObjectIDs: [AudioObjectID]
    /// The devices the app plays on, or last played on.
    var outputDeviceIDs: [AudioObjectID] = []

    var isPlaying: Bool { !playingProcessObjectIDs.isEmpty }

    static func == (lhs: AudioApp, rhs: AudioApp) -> Bool {
        lhs.id == rhs.id
            && lhs.name == rhs.name
            && lhs.processObjectIDs == rhs.processObjectIDs
            && lhs.playingProcessObjectIDs == rhs.playingProcessObjectIDs
            && lhs.outputDeviceIDs == rhs.outputDeviceIDs
    }
}

/// Finds audio processes and groups helpers under their app.
enum AudioProcessScanner {
    private struct Process {
        let pid: pid_t
        let bundleID: String?
        var owner: Owner
        var isPlaying: Bool
        /// Kept while silent, so a tap that wakes up is on the right device.
        var devices: [AudioObjectID] = []
    }

    private struct Owner {
        let key: String
        let name: String
        let bundleID: String?
        let icon: NSImage
        /// No app found yet. macOS may know it a moment later.
        var isGuess = false
    }

    private static let terminalBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty",
        "com.github.wez.wezterm",
        "co.zeit.hyper"
    ]

    /// These replay the sound of other apps, which would be processed twice.
    static let otherMixers: Set<String> = [
        "com.finetuneapp.FineTune",
        "com.rogueamoeba.soundsource",
        "com.bearisdriving.BGM.App",
        "com.bitgapp.eqmac"
    ]

    private static var iconCache: [String: NSImage] = [:]
    private static var processes: [AudioObjectID: Process] = [:]
    private static let ownPID = ProcessInfo.processInfo.processIdentifier

    /// Object IDs change when the audio service restarts.
    static func reset() {
        processes.removeAll()
    }

    /// - Parameter changed: the processes to ask whether they play, or `nil`
    ///   for all. Asking takes about half a millisecond each.
    static func scan(rereading changed: Set<AudioObjectID>? = nil) -> [AudioApp] {
        let ids: [AudioObjectID] = HAL.array(HAL.system, kAudioHardwarePropertyProcessObjectList)
        processes = processes.filter { ids.contains($0.key) }

        var groups: [String: (owner: Owner, all: [AudioObjectID], playing: [AudioObjectID], devices: Set<AudioObjectID>)] = [:]
        for objectID in ids {
            guard var process = processes[objectID] ?? process(objectID) else { continue }
            if process.owner.isGuess {
                process.owner = owner(for: process.pid, fallbackBundleID: process.bundleID)
            }
            if changed?.contains(objectID) ?? true {
                process.isPlaying = isPlaying(objectID)
            }
            if process.isPlaying, process.devices.isEmpty || changed?.contains(objectID) ?? true {
                let devices: [AudioObjectID] = HAL.array(objectID, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
                if !devices.isEmpty { process.devices = devices }
            }
            processes[objectID] = process

            let owner = process.owner
            guard !otherMixers.contains(owner.key) else { continue }
            var group = groups[owner.key] ?? (owner, [], [], [])
            group.all.append(objectID)
            if process.isPlaying { group.playing.append(objectID) }
            group.devices.formUnion(process.devices)
            groups[owner.key] = group
        }

        return groups.values.map { group in
            AudioApp(
                id: group.owner.key,
                name: group.owner.name,
                bundleID: group.owner.bundleID,
                icon: group.owner.icon,
                processObjectIDs: group.all.sorted(),
                playingProcessObjectIDs: group.playing.sorted(),
                outputDeviceIDs: group.devices.sorted()
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func process(_ objectID: AudioObjectID) -> Process? {
        guard let pid: pid_t = HAL.value(objectID, kAudioProcessPropertyPID, initial: pid_t(0)),
              pid > 0, pid != ownPID else { return nil }
        let bundleID = HAL.string(objectID, kAudioProcessPropertyBundleID).flatMap { $0.isEmpty ? nil : $0 }
        return Process(
            pid: pid,
            bundleID: bundleID,
            owner: owner(for: pid, fallbackBundleID: bundleID),
            isPlaying: isPlaying(objectID)
        )
    }

    private static func isPlaying(_ objectID: AudioObjectID) -> Bool {
        (HAL.value(objectID, kAudioProcessPropertyIsRunningOutput, initial: UInt32(0)) ?? 0) != 0
    }

    static func runningOtherMixer() -> String? {
        NSWorkspace.shared.runningApplications
            .first { $0.bundleIdentifier.map(otherMixers.contains) ?? false }?
            .localizedName
    }

    // MARK: - Mapping processes to apps

    private static func owner(for pid: pid_t, fallbackBundleID: String?) -> Owner {
        guard let app = NSRunningApplication(processIdentifier: pid) else {
            // Command-line tools often have no NSRunningApplication.
            if let command = executableName(of: pid) {
                return Owner(key: "proc:\(command)", name: command, bundleID: nil, icon: genericIcon(), isGuess: true)
            }
            let name = fallbackBundleID ?? "Process \(pid)"
            return Owner(key: fallbackBundleID ?? "proc:\(pid)", name: name, bundleID: fallbackBundleID, icon: genericIcon(), isGuess: true)
        }

        // Helpers like Chrome Helper live inside the bundle of their app.
        if let executable = app.executableURL, let appURL = outermostAppURL(for: executable) {
            return ownerForApp(at: appURL, fallbackName: app.localizedName)
        }

        // System helpers like WebKit's GPU process belong to another app.
        let responsible = responsibleProcess?(pid) ?? 0
        if responsible > 0, responsible != pid,
           let responsibleApp = NSRunningApplication(processIdentifier: responsible),
           let appURL = responsibleApp.bundleURL,
           let bundleID = Bundle(url: appURL)?.bundleIdentifier,
           !terminalBundleIDs.contains(bundleID) {
            return ownerForApp(at: appURL, fallbackName: responsibleApp.localizedName)
        }

        // Command-line tools get a row of their own. Name and ID can be empty.
        let trimmedName = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (trimmedName?.isEmpty == false ? trimmedName : nil)
            ?? app.executableURL?.lastPathComponent
            ?? fallbackBundleID
            ?? "Unknown"
        let bundleID = app.bundleIdentifier.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackBundleID
        let key = bundleID ?? "proc:\(name)"
        return Owner(key: key, name: name, bundleID: bundleID, icon: icon(for: app.bundleURL), isGuess: true)
    }

    private static func executableName(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func ownerForApp(at appURL: URL, fallbackName: String?) -> Owner {
        let bundleID = Bundle(url: appURL)?.bundleIdentifier
        let displayName = FileManager.default.displayName(atPath: appURL.path)
            .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
        let name = displayName.isEmpty ? (fallbackName ?? appURL.lastPathComponent) : displayName
        return Owner(key: bundleID ?? appURL.path, name: name, bundleID: bundleID, icon: icon(for: appURL))
    }

    private static func outermostAppURL(for executable: URL) -> URL? {
        let components = executable.pathComponents
        guard components.first == "/" else { return nil }
        var path = ""
        for component in components.dropFirst() {
            path += "/" + component
            if component.hasSuffix(".app") {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    private static func icon(for appURL: URL?) -> NSImage {
        let cacheKey = appURL?.path ?? "generic"
        if let cached = iconCache[cacheKey] { return cached }
        let image = appURL.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? genericIcon()
        iconCache[cacheKey] = image
        return image
    }

    private static func genericIcon() -> NSImage {
        NSImage(named: NSImage.applicationIconName) ?? NSImage(size: NSSize(width: 64, height: 64))
    }
}
