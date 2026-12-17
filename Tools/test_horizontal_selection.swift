// Opt-in Apple WebKit test host for test_horizontal_selection.mjs only.
// The caller supplies isolated inline SVG fixtures, never user documents.
import AppKit
import WebKit

struct Fixture: Decodable {
    let html: String
    let family: String
    let queries: [String]
}

@MainActor
final class Probe: NSObject, WKNavigationDelegate {
    let fixture: Fixture
    let view: WKWebView
    var matches: [Bool] = []

    init(_ fixture: Fixture) {
        self.fixture = fixture
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), configuration: config)
        super.init()
        view.navigationDelegate = self
    }

    func run() {
        view.loadHTMLString(fixture.html, baseURL: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { print("WebKit test timed out"); exit(2) }
        NSApplication.shared.run()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.callAsyncJavaScript("""
        const fonts = await document.fonts.load('10px ' + family, 'AV')
        await document.fonts.ready
        if (fonts.length !== 1 || fonts[0].status !== 'loaded') throw Error('Expected embedded face')
        const selection = getSelection()
        function select(first, end) {
            const range = document.createRange()
            if (!end) range.selectNodeContents(first)
            else { range.setStart(first.firstChild, 0); range.setEnd(end.firstChild, 1) }
            selection.removeAllRanges()
            selection.addRange(range)
            const value = selection.toString()
            selection.removeAllRanges()
            return value
        }
        return Array.from(document.querySelectorAll('svg'), svg => {
            const g = svg.querySelectorAll('tspan[data-tex-slot]')
            const page = svg.getBoundingClientRect()
            const glyphs = Array.from(g, span => {
                const range = document.createRange()
                range.selectNodeContents(span)
                const box = range.getBoundingClientRect()
                return [box.x-page.x, box.y-page.y, box.width, box.height]
            })
            return {whole:select(svg), inner:select(g[0], g[3]), middle:select(g[1], g[2]), glyphs}
        })
        """, arguments: ["family": fixture.family], in: nil, in: .page) { [self] result in
            do { find(try result.get()) }
            catch { print(error); exit(1) }
        }
    }

    func find(_ rows: Any) {
        if matches.count == fixture.queries.count {
            do {
                let data = try JSONSerialization.data(withJSONObject: ["rows": rows, "matches": matches])
                FileHandle.standardOutput.write(data)
                exit(0)
            } catch { print(error); exit(1) }
        }
        let settings = WKFindConfiguration()
        settings.caseSensitive = true
        settings.wraps = true
        view.find(fixture.queries[matches.count], configuration: settings) { [self] result in
            matches.append(result.matchFound)
            find(rows)
        }
    }
}

let fixture = try JSONDecoder().decode(Fixture.self, from: FileHandle.standardInput.readDataToEndOfFile())
MainActor.assumeIsolated {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let probe = Probe(fixture)
    withExtendedLifetime(probe) { probe.run() }
}
