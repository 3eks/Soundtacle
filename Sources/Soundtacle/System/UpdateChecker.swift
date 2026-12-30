import AppKit
import Foundation

/// Release number such as 1.2.3. Missing parts count as zero.
struct ReleaseVersion: Comparable {
    let parts: [Int]

    init?(_ text: String) {
        let numbers = text.trimmingPrefix("v").split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...3).contains(numbers.count), numbers.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        parts = numbers.compactMap { $0 } + Array(repeating: 0, count: 3 - numbers.count)
    }

    static func < (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }
}

/// Asks GitHub for the newest release, the only network access in the app. The
/// daily check is off until the user turns it on.
@MainActor
final class UpdateChecker: ObservableObject {
    enum State: Equatable {
        case idle, checking, upToDate, failed
        case available(version: String, page: URL)
    }

    struct Release: Decodable {
        let tag_name: String
        let html_url: URL
    }

    private static let automaticKey = "checksForUpdates"
    private static let lastCheckKey = "lastUpdateCheck"
    private static let day: TimeInterval = 24 * 60 * 60
    private static let hour: TimeInterval = 60 * 60

    @Published private(set) var state: State = .idle
    @Published var isAutomatic: Bool {
        didSet {
            defaults.set(isAutomatic, forKey: Self.automaticKey)
            if isAutomatic { checkIfDue() }
        }
    }

    private let defaults: UserDefaults
    private let session = URLSession(configuration: .ephemeral)
    private var timer: Timer?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isAutomatic = defaults.bool(forKey: Self.automaticKey)
    }

    func start() {
        checkIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: Self.hour, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.checkIfDue() }
        }
    }

    private func checkIfDue() {
        let last = defaults.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard isAutomatic, Date().timeIntervalSince(last) >= Self.day else { return }
        Task { await check() }
    }

    func check() async {
        guard state != .checking,
              let url = URL(string: "https://api.github.com/repos/\(ProjectInfo.repository)/releases/latest") else { return }
        state = .checking
        defaults.set(Date(), forKey: Self.lastCheckKey)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Soundtacle", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            state = Self.evaluate(try JSONDecoder().decode(Release.self, from: data), current: ProjectInfo.version)
        } catch {
            state = .failed
            // Try again in an hour, not tomorrow.
            defaults.set(Date().addingTimeInterval(Self.hour - Self.day), forKey: Self.lastCheckKey)
        }
    }

    static func evaluate(_ release: Release, current: String) -> State {
        guard let newest = ReleaseVersion(release.tag_name), let installed = ReleaseVersion(current),
              release.html_url.scheme == "https", release.html_url.host() == "github.com" else { return .failed }
        return newest > installed
            ? .available(version: String(release.tag_name.trimmingPrefix("v")), page: release.html_url)
            : .upToDate
    }
}
