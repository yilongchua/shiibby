import Foundation

/// "Check for updates" (Setup tab). Looks at the public GitHub repo for a
/// newer release. Runs only when the user presses the button: shiibby never
/// contacts GitHub on its own.
enum UpdateResult: Equatable {
    case upToDate(current: String)
    case available(latest: String, url: URL)
    case noReleases
    case failed(String)
}

enum UpdateChecker {
    static let repo = "yilongchua/shiibby"
    static let releasesPage = URL(string: "https://github.com/\(repo)/releases")!

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    /// "v1.2.3" / "1.2" → [1, 2, 3]. Non-numeric parts count as 0.
    static func parts(_ version: String) -> [Int] {
        var v = version.trimmingCharacters(in: .whitespaces)
        if v.lowercased().hasPrefix("v") { v.removeFirst() }
        v = String(v.split(whereSeparator: { $0 == "-" || $0 == "+" }).first ?? "")
        return v.split(separator: ".").map { Int($0) ?? 0 }
    }

    /// True when `latest` is a higher version than `current`.
    static func isNewer(_ latest: String, than current: String) -> Bool {
        let a = parts(latest), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Decides the result from the latest-release answer (status + JSON body).
    static func interpret(status: Int, body: Data, current: String) -> UpdateResult {
        if status == 404 { return .noReleases }
        guard status == 200 else { return .failed("GitHub answered with status \(status).") }
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            return .failed("Could not read GitHub's answer.")
        }
        // Never trust html_url: it can contain another host or dot-segment paths.
        // The releases page is a fixed, safe destination for the download link.
        let page = releasesPage
        return isNewer(tag, than: current) ? .available(latest: tag, url: page) : .upToDate(current: current)
    }

    static func check(completion: @escaping (UpdateResult) -> Void) {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let current = currentVersion
        URLSession.shared.dataTask(with: request) { data, response, error in
            let result: UpdateResult
            if let error {
                result = .failed("Could not reach GitHub (\(error.localizedDescription)).")
            } else if let http = response as? HTTPURLResponse {
                result = interpret(status: http.statusCode, body: data ?? Data(), current: current)
            } else {
                result = .failed("No answer from GitHub.")
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }
}
