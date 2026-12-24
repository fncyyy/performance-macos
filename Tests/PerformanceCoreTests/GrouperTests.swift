import Testing
@testable import PerformanceCore

private func process(_ pid: Int32, _ path: String, parent: Int32 = 1, responsible: Int32? = nil, name: String? = nil) -> ProcessReading {
    ProcessReading(
        key: ProcessKey(pid: pid, started: 1), parent: parent, responsible: responsible,
        name: name ?? String(path.split(separator: "/").last ?? ""), path: path
    )
}

@Suite struct GrouperTests {
    private func identity(_ pid: Int32, in processes: [ProcessReading]) -> AppIdentity {
        Grouper(processes).identity(of: processes.first { $0.key.pid == pid }!)
    }

    @Test func helpersBelongToTheirApp() {
        let helper = "/Applications/Google Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Google Chrome Helper"
        let result = identity(2, in: [process(2, helper)])
        #expect(result.name == "Google Chrome")
        #expect(result.kind == .app)
        #expect(result.path == "/Applications/Google Chrome.app")
    }

    @Test func webPagesBelongToTheBrowserThatOpenedThem() {
        let result = identity(3, in: [
            process(2, "/Applications/Safari.app/Contents/MacOS/Safari"),
            process(3, "/System/Library/Frameworks/WebKit.framework/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent", responsible: 2),
        ])
        #expect(result.name == "Safari")
    }

    @Test func buildOwnsItsCompilers() {
        let processes = [
            process(2, "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"),
            process(3, "/usr/bin/login", parent: 2), process(4, "/bin/zsh", parent: 3),
            process(5, "/usr/bin/make", parent: 4), process(6, "/bin/sh", parent: 5), process(7, "/usr/bin/clang", parent: 6),
        ]
        let result = identity(7, in: processes)
        #expect(result.name == "make")
        #expect(result.host == "Terminal")
        #expect(result.kind == .command)
        #expect(identity(4, in: processes).name == "zsh")
    }

    @Test func tmuxIsAHost() {
        let result = identity(4, in: [
            process(2, "/opt/homebrew/bin/tmux"), process(3, "/bin/zsh", parent: 2), process(4, "/opt/homebrew/bin/node", parent: 3),
        ])
        #expect(result.name == "node")
        #expect(result.host == "tmux")
    }

    @Test func systemProcessesGetPlainNames() {
        let result = identity(2, in: [process(2, "/System/Library/Frameworks/CoreServices.framework/Support/mds_stores")])
        #expect(result.name == "Spotlight index")
        #expect(result.kind == .system)
        #expect(result.summary != nil)
    }

    @Test func thirdPartyProcessCannotBorrowASystemName() {
        let result = identity(2, in: [process(2, "/Users/me/Downloads/mds_stores")])
        #expect(result.name == "mds_stores")
        #expect(result.kind == .background)
        #expect(result.summary == nil)
    }

    @Test func thirdPartyAppCannotBorrowASystemName() {
        let result = identity(2, in: [process(2, "/Applications/Dock.app/Contents/MacOS/Dock")])
        #expect(result.kind == .app)
        #expect(result.summary == nil)
    }

    @Test func versionedExecutablesUseTheirRealName() {
        #expect(identity(2, in: [process(2, "/Users/me/.local/share/claude/versions/2.1.0", name: "claude")]).name == "claude")
        #expect(identity(2, in: [process(2, "/opt/tool/versions/2.1.0", name: "2.1.0")]).name == "tool")
    }

    @Test func parentLoopsEnd() {
        let result = identity(2, in: [process(2, "/opt/a", parent: 3), process(3, "/opt/b", parent: 2)])
        #expect(result.kind == .background)
    }
}
