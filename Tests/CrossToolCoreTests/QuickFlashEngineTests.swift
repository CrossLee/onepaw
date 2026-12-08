import Foundation
import Testing
@testable import CrossToolCore

@Suite("Quick Flash Engine")
struct QuickFlashEngineTests {
    @Test("Classifies JSON and provides formatted and compacted output")
    func classifiesJSON() {
        let input = #"{"name":"一镜","v":2,"tags":["macOS","native"]}"#
        let result = QuickFlashEngine.classifyText(input)
        guard case .json(_, let formatted, let compacted, let byteCount) = result else {
            Issue.record("Expected JSON classification, got \(result)")
            return
        }
        #expect(formatted.contains("\n"))
        #expect(formatted.contains("\"name\""))
        #expect(!compacted.contains("\n"))
        #expect(byteCount == input.utf8.count)
    }

    @Test("Classifies URLs and decodes percent-encoded Chinese query parameters")
    func classifiesURL() {
        let input = "https://example.com/search?q=%E4%B8%80%E9%95%9C"
        let result = QuickFlashEngine.classifyText(input)
        guard case .url(let raw, let host, let decoded) = result else {
            Issue.record("Expected URL classification, got \(result)")
            return
        }
        #expect(raw == input)
        #expect(host == "example.com")
        #expect(decoded == "https://example.com/search?q=一镜")
    }

    @Test("Classifies HEX and RGB colors into HEX, RGB, and HSL")
    func classifiesColors() {
        let hexResult = QuickFlashEngine.classifyText("#f0b857")
        guard case .color(let hex, let rgb, let hsl, _, _, _) = hexResult else {
            Issue.record("Expected color classification, got \(hexResult)")
            return
        }
        #expect(hex == "#F0B857")
        #expect(rgb == "rgb(240, 184, 87)")
        #expect(hsl.hasPrefix("hsl("))

        let rgbResult = QuickFlashEngine.classifyText("rgb(240, 184, 87)")
        guard case .color(let hex2, _, _, _, _, _) = rgbResult else {
            Issue.record("Expected rgb() color classification, got \(rgbResult)")
            return
        }
        #expect(hex2 == "#F0B857")
    }

    @Test("Classifies 10-digit and 13-digit Unix timestamps deterministically")
    func classifiesTimestamps() {
        let utc = TimeZone(secondsFromGMT: 0)!
        let secResult = QuickFlashEngine.classifyText("1700000000", timeZone: utc)
        guard case .timestamp(_, let localDate, let iso, let isMs) = secResult else {
            Issue.record("Expected seconds timestamp classification, got \(secResult)")
            return
        }
        #expect(!isMs)
        #expect(localDate == "2023-11-14 22:13:20")
        #expect(iso == "2023-11-14T22:13:20Z")

        let msResult = QuickFlashEngine.classifyText("1700000000000", timeZone: utc)
        guard case .timestamp(_, _, _, let isMs2) = msResult else {
            Issue.record("Expected milliseconds timestamp classification, got \(msResult)")
            return
        }
        #expect(isMs2)
    }

    @Test("Classifies valid UTF-8 Base64 strings")
    func classifiesBase64() {
        let encoded = Base64TextEncoder.encode("OnePane 2.0 一镜")
        let result = QuickFlashEngine.classifyText(encoded)
        guard case .base64(_, let decoded) = result else {
            Issue.record("Expected base64 classification, got \(result)")
            return
        }
        #expect(decoded == "OnePane 2.0 一镜")
    }

    @Test("Evaluates inline math safely and ignores plain numbers or invalid expressions")
    func evaluatesMathSafely() {
        guard case .math(_, let value1) = QuickFlashEngine.evaluateInline("(1280 * 0.75) + 48") else {
            Issue.record("Expected inline math evaluation")
            return
        }
        #expect(value1 == "1008")

        guard case .math(_, let value2) = QuickFlashEngine.evaluateInline("2^10") else {
            Issue.record("Expected power evaluation")
            return
        }
        #expect(value2 == "1024")

        #expect(QuickFlashEngine.evaluateInline("100 / 0") == nil)
        #expect(QuickFlashEngine.evaluateInline("42") == nil)
    }

    @Test("Searches commands by Chinese pinyin initials and keywords")
    func searchesCommandsByPinyin() {
        #expect(QuickFlashEngine.searchCommands("jt").contains(.screenshotRegion))
        #expect(QuickFlashEngine.searchCommands("lp").contains(.screenRecord))
        #expect(QuickFlashEngine.searchCommands("ys").contains(.imageCompress))
        #expect(QuickFlashEngine.searchCommands("fy").contains(.translateText))
        #expect(QuickFlashEngine.searchCommands("qs").contains(.colorPicker))
    }

    @Test("Streams SHA-256 hash in bounded chunks")
    func computesStreamingSHA256() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("quick-flash-sha-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("hello".utf8).write(to: url)

        let digest = try QuickFlashEngine.sha256Hex(forFileAt: url)
        #expect(digest == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
    }
}
