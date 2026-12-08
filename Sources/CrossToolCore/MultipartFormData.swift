import Foundation

public struct MultipartFile: Equatable, Sendable {
    public let fieldName: String
    public let filename: String
    public let contentType: String?
    public let data: Data
}

public struct MultipartFileSlice: Equatable, Sendable {
    public let fieldName: String
    public let filename: String
    public let contentType: String?
    public let byteRange: Range<Data.Index>
}

public enum MultipartFormData {
    public static func boundary(from contentType: String) -> String? {
        for component in contentType.split(separator: ";") {
            let trimmed = component.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.lowercased().hasPrefix("boundary=") else { continue }
            var value = String(trimmed.dropFirst("boundary=".count))
            if value.hasPrefix("\"") && value.hasSuffix("\"") {
                value.removeFirst()
                value.removeLast()
            }
            return value.isEmpty ? nil : value
        }
        return nil
    }

    public static func firstFile(in body: Data, boundary: String) -> MultipartFile? {
        guard let slice = firstFileSlice(in: body, boundary: boundary) else { return nil }
        return MultipartFile(
            fieldName: slice.fieldName,
            filename: slice.filename,
            contentType: slice.contentType,
            data: Data(body[slice.byteRange])
        )
    }

    /// Locates the first uploaded file part and returns its exact byte range
    /// inside `body` without copying the payload bytes into a second buffer.
    public static func firstFileSlice(in body: Data, boundary: String) -> MultipartFileSlice? {
        let marker = Data("--\(boundary)".utf8)
        let separator = Data("\r\n\r\n".utf8)
        var searchStart = body.startIndex

        while let markerRange = body.range(of: marker, in: searchStart..<body.endIndex) {
            var partStart = markerRange.upperBound
            if body.distance(from: partStart, to: body.endIndex) >= 2,
               body[partStart] == 45,
               body[body.index(after: partStart)] == 45 {
                break
            }
            if body.distance(from: partStart, to: body.endIndex) >= 2,
               body[partStart] == 13,
               body[body.index(after: partStart)] == 10 {
                partStart = body.index(partStart, offsetBy: 2)
            }
            guard let nextMarker = body.range(of: marker, in: partStart..<body.endIndex) else {
                break
            }
            var partEnd = nextMarker.lowerBound
            if body.distance(from: partStart, to: partEnd) >= 2 {
                let prev1 = body.index(before: partEnd)
                let prev2 = body.index(before: prev1)
                if body[prev2] == 13, body[prev1] == 10 {
                    partEnd = prev2
                }
            }
            if let headerRange = body.range(of: separator, in: partStart..<partEnd),
               let headerText = String(data: body[partStart..<headerRange.lowerBound], encoding: .utf8),
               let dispositionLine = headerText.components(separatedBy: "\r\n")
                    .first(where: { $0.lowercased().hasPrefix("content-disposition:") }),
               let filename = quotedValue(named: "filename", in: dispositionLine) {
                let fieldName = quotedValue(named: "name", in: dispositionLine) ?? "file"
                let contentType = headerText.components(separatedBy: "\r\n")
                    .first(where: { $0.lowercased().hasPrefix("content-type:") })
                    .flatMap { line -> String? in
                        guard let colon = line.firstIndex(of: ":") else { return nil }
                        return line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                return MultipartFileSlice(
                    fieldName: fieldName,
                    filename: filename,
                    contentType: contentType,
                    byteRange: headerRange.upperBound..<partEnd
                )
            }
            searchStart = nextMarker.upperBound
        }
        return nil
    }

    private static func quotedValue(named name: String, in line: String) -> String? {
        let prefix = "\(name)=\""
        guard let range = line.range(of: prefix, options: .caseInsensitive) else { return nil }
        let start = range.upperBound
        guard let end = line[start...].firstIndex(of: "\"") else { return nil }
        return String(line[start..<end])
    }
}
