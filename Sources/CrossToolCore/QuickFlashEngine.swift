import CryptoKit
import Foundation

// MARK: - Classified Input Content

public enum QuickFlashContent: Equatable, Sendable {
    case empty
    case image(
        pixelWidth: Int,
        pixelHeight: Int,
        byteCount: Int64,
        formatLabel: String,
        fileURL: URL?
    )
    case files(urls: [URL], totalBytes: Int64, allAreImages: Bool)
    case json(raw: String, formatted: String, compacted: String, byteCount: Int)
    case url(raw: String, host: String, decoded: String?)
    case color(hex: String, rgb: String, hsl: String, red: Double, green: Double, blue: Double)
    case timestamp(raw: String, localDate: String, iso8601: String, isMilliseconds: Bool)
    case base64(raw: String, decodedText: String)
    case text(String)
}

// MARK: - Inline Live Evaluation (Typed directly into Flash Bar)

public enum QuickFlashInlineEvaluation: Equatable, Sendable {
    case math(expression: String, result: String)
    case color(hex: String, rgb: String, hsl: String, red: Double, green: Double, blue: Double)
    case timestamp(raw: String, localDate: String, iso8601: String)
}

// MARK: - Built-in Command Search Catalog (Supports Pinyin Initials)

public enum QuickFlashToolAction: String, CaseIterable, Identifiable, Sendable {
    case screenshotRegion
    case screenshotScrolling
    case screenshotWindow
    case screenRecord
    case colorPicker
    case imageCompress
    case translateText
    case lanShare
    case formatJSON
    case clipboardHistory
    case toggleScrollDirection
    case openMainWindow
    case openSettings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .screenshotRegion: return "区域截图"
        case .screenshotScrolling: return "滚动长图"
        case .screenshotWindow: return "窗口截图"
        case .screenRecord: return "屏幕录制"
        case .colorPicker: return "屏幕取色"
        case .imageCompress: return "图片压缩"
        case .translateText: return "文本翻译"
        case .lanShare: return "局域网快传"
        case .formatJSON: return "格式化 JSON"
        case .clipboardHistory: return "复制历史"
        case .toggleScrollDirection: return "滚动方向"
        case .openMainWindow: return "主窗口"
        case .openSettings: return "设置"
        }
    }

    public var systemImage: String {
        switch self {
        case .screenshotRegion: return "viewfinder"
        case .screenshotScrolling: return "arrow.up.and.down.text.horizontal"
        case .screenshotWindow: return "macwindow"
        case .screenRecord: return "record.circle"
        case .colorPicker: return "eyedropper"
        case .imageCompress: return "photo.badge.arrow.down"
        case .translateText: return "character.book.closed"
        case .lanShare: return "dot.radiowaves.left.and.right"
        case .formatJSON: return "chevron.left.forwardslash.chevron.right"
        case .clipboardHistory: return "clock.arrow.circlepath"
        case .toggleScrollDirection: return "computermouse"
        case .openMainWindow: return "macwindow.on.rectangle"
        case .openSettings: return "gearshape"
        }
    }

    /// Search tokens including Chinese pinyin initials and English aliases.
    public var searchTokens: [String] {
        switch self {
        case .screenshotRegion: return ["区域截图", "截图", "jt", "qyjt", "jietu", "screenshot", "capture"]
        case .screenshotScrolling: return ["滚动长图", "长截图", "cjt", "gdct", "changtu", "scroll"]
        case .screenshotWindow: return ["窗口截图", "ckjt", "window"]
        case .screenRecord: return ["屏幕录制", "录屏", "lp", "pmlz", "luping", "record", "video"]
        case .colorPicker: return ["屏幕取色", "取色", "颜色", "qs", "pmqs", "quse", "color", "hex"]
        case .imageCompress: return ["图片压缩", "压缩", "ys", "tpys", "yasuo", "compress", "image"]
        case .translateText: return ["文本翻译", "翻译", "fy", "wbfy", "fanyi", "translate"]
        case .lanShare: return ["局域网快传", "共享", "快传", "传文件", "kc", "fx", "gx", "jyw", "share", "lan"]
        case .formatJSON: return ["格式化 json", "json", "开发工具", "kf", "dev", "base64", "uuid"]
        case .clipboardHistory: return ["复制历史", "剪贴板", "历史", "ls", "fzls", "jtb", "history", "clipboard"]
        case .toggleScrollDirection: return ["滚动方向", "鼠标", "滚轮", "gd", "gdfx", "scroll", "mouse"]
        case .openMainWindow: return ["主窗口", "工作台", "zc", "zck", "home", "main"]
        case .openSettings: return ["设置", "偏好", "快捷键", "sz", "kjj", "settings", "preferences"]
        }
    }
}

// MARK: - Smart Content Classifier & Evaluators

public enum QuickFlashEngine {
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "jfif", "heic", "heif", "tiff", "tif", "webp", "bmp", "gif",
    ]

    /// Classifies pasted/clipboard text into the highest-signal actionable type.
    public static func classifyText(_ rawText: String, timeZone: TimeZone = .current) -> QuickFlashContent {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }

        // 1. Color (#RRGGBB, #RGB, rgb(r,g,b))
        if let color = parseColor(trimmed) {
            return .color(
                hex: color.hex,
                rgb: color.rgb,
                hsl: color.hsl,
                red: color.red,
                green: color.green,
                blue: color.blue
            )
        }

        // 2. Unix Timestamp (10-digit seconds or 13-digit milliseconds)
        if let ts = parseTimestamp(trimmed, timeZone: timeZone) {
            return .timestamp(
                raw: trimmed,
                localDate: ts.localDate,
                iso8601: ts.iso8601,
                isMilliseconds: ts.isMilliseconds
            )
        }

        // 3. URL (http / https)
        if let urlInfo = parseURL(trimmed) {
            return .url(raw: trimmed, host: urlInfo.host, decoded: urlInfo.decoded)
        }

        // 4. Valid JSON object or array
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
           trimmed.utf8.count <= JSONTextFormatter.maximumInputBytes,
           let formatted = try? JSONTextFormatter.format(trimmed) {
            let compacted = compactJSON(trimmed) ?? trimmed
            return .json(
                raw: trimmed,
                formatted: formatted,
                compacted: compacted,
                byteCount: trimmed.utf8.count
            )
        }

        // 5. Decodable UTF-8 Base64 string (avoid matching normal short words)
        if let decoded = decodeLikelyBase64(trimmed) {
            return .base64(raw: trimmed, decodedText: decoded)
        }

        return .text(rawText)
    }

    /// Evaluates live typed input for immediate inline answers (math, color, timestamp).
    public static func evaluateInline(_ query: String, timeZone: TimeZone = .current) -> QuickFlashInlineEvaluation? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let color = parseColor(trimmed) {
            return .color(
                hex: color.hex,
                rgb: color.rgb,
                hsl: color.hsl,
                red: color.red,
                green: color.green,
                blue: color.blue
            )
        }

        if let ts = parseTimestamp(trimmed, timeZone: timeZone) {
            return .timestamp(raw: trimmed, localDate: ts.localDate, iso8601: ts.iso8601)
        }

        if let value = evaluateMathExpression(trimmed) {
            return .math(expression: trimmed, result: formatNumber(value))
        }

        return nil
    }

    /// Filters built-in tool commands using Chinese characters, pinyin initials, or English aliases.
    public static func searchCommands(_ query: String) -> [QuickFlashToolAction] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            return [
                .screenshotRegion,
                .screenRecord,
                .colorPicker,
                .imageCompress,
                .translateText,
                .lanShare,
            ]
        }

        let scored: [(action: QuickFlashToolAction, score: Int)] = QuickFlashToolAction.allCases.compactMap { action in
            var bestScore = Int.max
            for token in action.searchTokens {
                let lower = token.lowercased()
                if lower == trimmed {
                    bestScore = min(bestScore, 0)
                } else if lower.hasPrefix(trimmed) {
                    bestScore = min(bestScore, 1)
                } else if lower.contains(trimmed) {
                    bestScore = min(bestScore, 2)
                }
            }
            return bestScore < Int.max ? (action, bestScore) : nil
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score < rhs.score }
                return QuickFlashToolAction.allCases.firstIndex(of: lhs.action)!
                    < QuickFlashToolAction.allCases.firstIndex(of: rhs.action)!
            }
            .map(\.action)
    }

    /// Streams file bytes in 64 KB chunks to compute SHA-256 without loading large files into RAM.
    public static func sha256Hex(forFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 64 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func isImageFile(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    // MARK: - Compact JSON

    public static func compactJSON(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let compactData = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else {
            return nil
        }
        return String(data: compactData, encoding: .utf8)
    }

    // MARK: - URL Detection

    private static func parseURL(_ text: String) -> (host: String, decoded: String?)? {
        guard !text.contains(where: \.isWhitespace),
              text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://"),
              let components = URLComponents(string: text),
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        let decoded = text.removingPercentEncoding
        return (host, decoded == text ? nil : decoded)
    }

    // MARK: - Color Parsing

    public struct ParsedColor: Equatable, Sendable {
        public let hex: String
        public let rgb: String
        public let hsl: String
        public let red: Double
        public let green: Double
        public let blue: Double
    }

    public static func parseColor(_ text: String) -> ParsedColor? {
        var rByte: Int?
        var gByte: Int?
        var bByte: Int?

        if text.hasPrefix("#") {
            let hexDigits = String(text.dropFirst())
            if hexDigits.count == 6, let value = Int(hexDigits, radix: 16) {
                rByte = (value >> 16) & 0xFF
                gByte = (value >> 8) & 0xFF
                bByte = value & 0xFF
            } else if hexDigits.count == 3, let value = Int(hexDigits, radix: 16) {
                let r = (value >> 8) & 0xF
                let g = (value >> 4) & 0xF
                let b = value & 0xF
                rByte = r * 17
                gByte = g * 17
                bByte = b * 17
            }
        } else if text.lowercased().hasPrefix("rgb("), text.hasSuffix(")") {
            let inner = text.dropFirst(4).dropLast()
            let parts = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 3,
               let r = Int(parts[0]), (0...255).contains(r),
               let g = Int(parts[1]), (0...255).contains(g),
               let b = Int(parts[2]), (0...255).contains(b) {
                rByte = r
                gByte = g
                bByte = b
            }
        }

        guard let r = rByte, let g = gByte, let b = bByte else { return nil }
        let sampled = ScreenSampledColor(red: UInt8(r), green: UInt8(g), blue: UInt8(b))
        return ParsedColor(
            hex: sampled.hexText,
            rgb: sampled.rgbText,
            hsl: sampled.hslText,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0
        )
    }

    // MARK: - Timestamp Parsing

    private static func parseTimestamp(
        _ text: String,
        timeZone: TimeZone
    ) -> (localDate: String, iso8601: String, isMilliseconds: Bool)? {
        guard text.allSatisfy(\.isASCII),
              text.allSatisfy(\.isNumber),
              text.count == 10 || text.count == 13,
              let raw = Double(text) else {
            return nil
        }
        let isMs = text.count == 13
        let seconds = isMs ? raw / 1000.0 : raw
        // Plausible modern Unix timestamp range: 2001-01-01 .. 2100-01-01
        guard seconds >= 978_307_200 && seconds <= 4_102_444_800 else { return nil }

        let date = Date(timeIntervalSince1970: seconds)
        let localFormatter = DateFormatter()
        localFormatter.locale = Locale(identifier: "en_US_POSIX")
        localFormatter.timeZone = timeZone
        localFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = timeZone
        return (localFormatter.string(from: date), isoFormatter.string(from: date), isMs)
    }

    // MARK: - Likely Base64 Decoder

    private static func decodeLikelyBase64(_ text: String) -> String? {
        guard text.count >= 8,
              text.count <= 32_768,
              text.count % 4 == 0,
              !text.contains(where: \.isWhitespace) else {
            return nil
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
        guard text.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        // Require at least one signal (padding `=`, `+`, `/`, or mixed case + digits) so plain English words aren't hijacked
        let hasSignal = text.contains("=") || text.contains("+") || text.contains("/")
            || (text.contains(where: \.isUppercase) && text.contains(where: \.isLowercase) && text.contains(where: \.isNumber))
        guard hasSignal,
              let data = Data(base64Encoded: text),
              !data.isEmpty,
              let decoded = String(data: data, encoding: .utf8),
              decoded != text,
              decoded.unicodeScalars.allSatisfy({ $0.value == 9 || $0.value == 10 || $0.value == 13 || $0.value >= 32 }) else {
            return nil
        }
        return decoded
    }

    // MARK: - Safe Recursive-Descent Math Evaluator

    public static func evaluateMathExpression(_ expression: String) -> Double? {
        let operators: Set<Character> = ["+", "-", "*", "/", "%", "^", "×", "÷"]
        guard expression.contains(where: { operators.contains($0) }) else { return nil }

        let normalized = expression
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .filter { !$0.isWhitespace }

        guard !normalized.isEmpty else { return nil }
        var parser = MathParser(chars: Array(normalized))
        guard let value = parser.parseExpression(),
              parser.isAtEnd,
              value.isFinite else {
            return nil
        }
        return value
    }

    private static func formatNumber(_ value: Double) -> String {
        if value.rounded() == value && abs(value) < 1e15 {
            return String(Int64(value))
        }
        let formatted = String(format: "%.6f", value)
        var trimmed = formatted
        while trimmed.contains(".") && (trimmed.hasSuffix("0") || trimmed.hasSuffix(".")) {
            trimmed.removeLast()
        }
        return trimmed
    }

    private struct MathParser {
        let chars: [Character]
        var index = 0

        var isAtEnd: Bool { index >= chars.count }

        mutating func parseExpression() -> Double? {
            guard var left = parseTerm() else { return nil }
            while !isAtEnd {
                let op = chars[index]
                guard op == "+" || op == "-" else { break }
                index += 1
                guard let right = parseTerm() else { return nil }
                left = op == "+" ? left + right : left - right
            }
            return left
        }

        mutating func parseTerm() -> Double? {
            guard var left = parsePower() else { return nil }
            while !isAtEnd {
                let op = chars[index]
                guard op == "*" || op == "/" || op == "%" else { break }
                index += 1
                guard let right = parsePower() else { return nil }
                switch op {
                case "*": left *= right
                case "/":
                    guard right != 0 else { return nil }
                    left /= right
                case "%":
                    guard right != 0 else { return nil }
                    left = left.truncatingRemainder(dividingBy: right)
                default: break
                }
            }
            return left
        }

        mutating func parsePower() -> Double? {
            guard let base = parseFactor() else { return nil }
            if !isAtEnd, chars[index] == "^" {
                index += 1
                guard let exponent = parsePower() else { return nil }
                let result = pow(base, exponent)
                return result.isFinite ? result : nil
            }
            return base
        }

        mutating func parseFactor() -> Double? {
            guard !isAtEnd else { return nil }
            if chars[index] == "+" {
                index += 1
                return parseFactor()
            }
            if chars[index] == "-" {
                index += 1
                return parseFactor().map { -$0 }
            }
            if chars[index] == "(" {
                index += 1
                guard let inner = parseExpression(), !isAtEnd, chars[index] == ")" else {
                    return nil
                }
                index += 1
                return inner
            }

            let start = index
            var sawDot = false
            while !isAtEnd {
                let c = chars[index]
                if c.isASCII && c.isNumber {
                    index += 1
                } else if c == "." && !sawDot {
                    sawDot = true
                    index += 1
                } else {
                    break
                }
            }
            guard index > start else { return nil }
            return Double(String(chars[start..<index]))
        }
    }
}
