import Foundation

func runUpdateCheckerTests() -> [String] {
    var f: [String] = []
    func expect(_ ok: Bool, _ msg: String) { if !ok { f.append(msg) } }
    expect(UpdateChecker.isNewer("v0.2.0", than: "0.1.0"), "minor bump is newer")
    expect(UpdateChecker.isNewer("1.0", than: "0.9.9"), "major bump is newer")
    expect(!UpdateChecker.isNewer("v0.1.0", than: "0.1.0"), "same version is not newer")
    expect(!UpdateChecker.isNewer("0.1", than: "0.1.0"), "0.1 equals 0.1.0")
    expect(!UpdateChecker.isNewer("0.0.9", than: "0.1.0"), "older is not newer")
    expect(UpdateChecker.isNewer("0.10.0", than: "0.9.0"), "compares numbers, not text")
    let body = Data(#"{"tag_name":"v0.2.0","html_url":"https://github.com/yilongchua/shiibby/releases/tag/v0.2.0"}"#.utf8)
    if case .available(let v, let url) = UpdateChecker.interpret(status: 200, body: body, current: "0.1.0") {
        expect(v == "v0.2.0", "reports the tag")
        expect(url == UpdateChecker.releasesPage, "opens the fixed repository releases page")
    } else { f.append("newer release is available") }
    expect(UpdateChecker.interpret(status: 200, body: body, current: "0.2.0") == .upToDate(current: "0.2.0"), "up to date")
    expect(UpdateChecker.interpret(status: 404, body: Data(), current: "0.1.0") == .noReleases, "404 = no releases yet")
    if case .failed = UpdateChecker.interpret(status: 500, body: Data(), current: "0.1.0") {} else { f.append("500 fails") }
    if case .failed = UpdateChecker.interpret(status: 200, body: Data("nope".utf8), current: "0.1.0") {} else { f.append("bad body fails") }
    for badURL in [
        "file:///tmp/shiibby-release",
        "https://example.com/yilongchua/shiibby/releases/tag/v0.2.0",
        "https://github.com/yilongchua/shiibby/releases/../../other/repo/releases/tag/v0.2.0",
        "https://github.com/yilongchua/shiibby/releases/%2e%2e/%2e%2e/other/repo/releases/tag/v0.2.0",
        "https://github.com/yilongchua/shiibby/releases/%2e%2e%2f%2e%2e%2fother/repo/releases/tag/v0.2.0",
        "https://user@github.com:443/yilongchua/shiibby/releases/tag/v0.2.0",
    ] {
        let json = "{\"tag_name\":\"v0.2.0\",\"html_url\":\"\(badURL)\"}"
        if case .available(_, let url) = UpdateChecker.interpret(status: 200, body: Data(json.utf8), current: "0.1.0") {
            expect(url == UpdateChecker.releasesPage, "response URL cannot override the fixed releases page")
        } else { f.append("newer release with unexpected URL should still be available") }
    }
    return f
}
