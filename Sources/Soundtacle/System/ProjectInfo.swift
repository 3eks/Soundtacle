import AppKit
import Foundation

enum ProjectInfo {
    static let version = string("CFBundleShortVersionString") ?? "development"

    static let repository = "3eks/Soundtacle"
    static let repositoryURL = URL(string: "https://github.com/\(repository)")!

    static let supportURL = URL(string: "https://ko-fi.com/koroliner")!

    private static func string(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else { return nil }
        return value
    }
}
