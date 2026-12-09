import CoreGraphics
import Foundation

/// Resource and matching limits used by ``LongScreenshotAccumulator``.
public struct LongScreenshotLimits: Equatable, Sendable {
    public let maximumPixelCount: Int
    public let maximumHeight: Int
    public let minimumOverlapPixels: Int
    public let minimumNewContentPixels: Int
    public let sampleWidth: Int
    public let maximumMeanDifference: Double
    public let duplicateMeanDifference: Double

    public init(
        maximumPixelCount: Int = 64_000_000,
        maximumHeight: Int = 40_000,
        minimumOverlapPixels: Int = 24,
        minimumNewContentPixels: Int = 8,
        sampleWidth: Int = 64,
        maximumMeanDifference: Double = 0.08,
        duplicateMeanDifference: Double = 0.003
    ) {
        self.maximumPixelCount = max(1, maximumPixelCount)
        self.maximumHeight = max(1, maximumHeight)
        self.minimumOverlapPixels = max(2, minimumOverlapPixels)
        self.minimumNewContentPixels = max(1, minimumNewContentPixels)
        self.sampleWidth = min(max(16, sampleWidth), 192)
        self.maximumMeanDifference = min(max(maximumMeanDifference, 0.01), 0.5)
        self.duplicateMeanDifference = min(
            max(duplicateMeanDifference, 0),
            self.maximumMeanDifference
        )
    }
}

public enum LongScreenshotStitchError: LocalizedError, Equatable {
    case invalidFrameDimensions
    case widthMismatch(expected: Int, actual: Int)
    case duplicateFrame
    case ambiguousOverlap
    case directionChanged
    case insufficientOverlap
    case lowConfidence(Double)
    case exceedsPixelLimit(maximum: Int)
    case exceedsHeightLimit(maximum: Int)
    case imageSamplingFailed
    case renderingFailed

    public var errorDescription: String? {
        switch self {
        case .invalidFrameDimensions:
            return "截图画面尺寸无效"
        case let .widthMismatch(expected, actual):
            return "新画面宽度为 \(actual) 像素，与首屏的 \(expected) 像素不一致"
        case .duplicateFrame:
            return "这一屏与上一屏几乎相同，请继续滚动后再采集"
        case .ambiguousOverlap:
            return "页面中存在重复内容，无法可靠确定接缝；请少滚动一些后重试"
        case .directionChanged:
            return "检测到滚动方向改变；请继续沿原方向滚动，避免内容重复"
        case .insufficientOverlap:
            return "没有找到足够的上下重叠区域，请少滚动一些后重试"
        case let .lowConfidence(confidence):
            return "画面重叠匹配不够可靠（置信度 \(Int((confidence * 100).rounded()))%），请回滚一些后重试"
        case let .exceedsPixelLimit(maximum):
            return "长截图超过 \(maximum / 1_000_000) 百万像素上限，请先完成当前截图"
        case let .exceedsHeightLimit(maximum):
            return "长截图高度超过 \(maximum) 像素上限，请先完成当前截图"
        case .imageSamplingFailed:
            return "无法分析这一屏的图像内容"
        case .renderingFailed:
            return "无法生成拼接后的长截图"
        }
    }
}

public enum LongScreenshotScrollDirection: String, Equatable, Sendable {
    case downward
    case upward
}

public struct LongScreenshotAppendResult: Equatable, Sendable {
    public let overlapPixels: Int
    public let appendedPixels: Int
    public let confidence: Double
    public let direction: LongScreenshotScrollDirection

    public init(
        overlapPixels: Int,
        appendedPixels: Int,
        confidence: Double,
        direction: LongScreenshotScrollDirection = .downward
    ) {
        self.overlapPixels = overlapPixels
        self.appendedPixels = appendedPixels
        self.confidence = confidence
        self.direction = direction
    }
}

/// Incrementally joins manually-scrolled captures into one vertical image.
///
/// Matching is only performed between the most recent accepted frame and the
/// new frame. Each possible vertical offset receives a small, fixed-width row
/// comparison and only a bounded number of candidates is verified in detail.
/// As a result, appending a frame is linear in its height instead of comparing
/// every pixel against an ever-growing output image.
public final class LongScreenshotAccumulator {
    private struct Segment {
        let image: CGImage
    }

    private struct FrameAnalysis {
        let width: Int
        let height: Int
        let sampleWidth: Int
        let luminance: [UInt8]
        let informativeRows: [Int]

        func rowDifference(to other: FrameAnalysis, row: Int, otherRow: Int) -> Double {
            let firstOffset = row * sampleWidth
            let secondOffset = otherRow * sampleWidth
            let count = sampleWidth
            var difference = 0
            luminance.withUnsafeBufferPointer { firstBuffer in
                other.luminance.withUnsafeBufferPointer { secondBuffer in
                    var column = 0
                    while column < count {
                        let delta = Int(firstBuffer[firstOffset + column])
                            - Int(secondBuffer[secondOffset + column])
                        difference += delta < 0 ? -delta : delta
                        column += 1
                    }
                }
            }
            return Double(difference) / Double(count * 255)
        }

        func informativeRowIndexRange(in range: Range<Int>) -> Range<Int> {
            guard !informativeRows.isEmpty, range.lowerBound < range.upperBound else {
                return 0..<0
            }
            let start = lowerBoundIndex(for: range.lowerBound)
            let end = lowerBoundIndex(for: range.upperBound)
            return start..<end
        }

        private func lowerBoundIndex(for value: Int) -> Int {
            var low = 0
            var high = informativeRows.count
            while low < high {
                let mid = (low + high) / 2
                if informativeRows[mid] < value {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            return low
        }
    }

    private struct OverlapScore {
        let difference: Double
        let fullDifference: Double
        let informativeRowCount: Int
    }

    private struct CoarseCandidate {
        let overlap: Int
        let score: OverlapScore
    }

    private struct StaticMargins {
        let top: Int
        let bottom: Int
    }

    private struct OverlapMatch {
        let overlapPixels: Int
        let confidence: Double
        let meanDifference: Double
    }

    private struct OverlapAttempt {
        let match: OverlapMatch?
        let error: LongScreenshotStitchError?
    }

    private let limits: LongScreenshotLimits
    private var segments: [Segment]
    private var lastAnalysis: FrameAnalysis

    public private(set) var outputHeight: Int
    public let outputWidth: Int
    public private(set) var direction: LongScreenshotScrollDirection?

    public var frameCount: Int { segments.count }
    public var outputPixelCount: Int { outputWidth * outputHeight }

    public init(
        firstFrame: CGImage,
        limits: LongScreenshotLimits = LongScreenshotLimits()
    ) throws {
        guard firstFrame.width > 0, firstFrame.height > 0 else {
            throw LongScreenshotStitchError.invalidFrameDimensions
        }
        self.limits = limits
        outputWidth = firstFrame.width
        outputHeight = firstFrame.height
        try Self.validateOutputSize(
            width: outputWidth,
            height: outputHeight,
            limits: limits
        )
        lastAnalysis = try Self.makeAnalysis(for: firstFrame, sampleWidth: limits.sampleWidth)
        segments = [Segment(image: firstFrame)]
    }

    @discardableResult
    public func append(
        _ frame: CGImage,
        preferredDirection: LongScreenshotScrollDirection? = nil
    ) throws -> LongScreenshotAppendResult {
        guard frame.width > 0, frame.height > 0 else {
            throw LongScreenshotStitchError.invalidFrameDimensions
        }
        guard frame.width == outputWidth else {
            throw LongScreenshotStitchError.widthMismatch(
                expected: outputWidth,
                actual: frame.width
            )
        }

        // Reject a frame that can never fit within the configured output
        // limits before allocating its luminance analysis buffer. Since the
        // sampled width never exceeds the source width, this also bounds the
        // analysis allocation by maximumPixelCount.
        try Self.validateOutputSize(
            width: frame.width,
            height: frame.height,
            limits: limits
        )

        let nextAnalysis = try Self.makeAnalysis(for: frame, sampleWidth: limits.sampleWidth)
        if Self.alignedDifference(lastAnalysis, nextAnalysis) <= limits.duplicateMeanDifference {
            throw LongScreenshotStitchError.duplicateFrame
        }

        let match = try Self.directionalMatch(
            previous: lastAnalysis,
            next: nextAnalysis,
            lockedDirection: direction,
            preferredDirection: preferredDirection,
            limits: limits
        )
        let appendedPixels = frame.height - match.overlapPixels
        guard appendedPixels >= limits.minimumNewContentPixels else {
            throw LongScreenshotStitchError.duplicateFrame
        }

        let (newHeight, overflow) = outputHeight.addingReportingOverflow(appendedPixels)
        guard !overflow else {
            throw LongScreenshotStitchError.exceedsHeightLimit(maximum: limits.maximumHeight)
        }
        try Self.validateOutputSize(width: outputWidth, height: newHeight, limits: limits)

        // Keep only an independent copy of the newly revealed strip. Retaining
        // every full source frame would allow tiny scroll steps to consume
        // gigabytes while the final image still remained below its pixel cap.
        let newContent: CGImage
        switch match.direction {
        case .downward:
            newContent = try Self.copyNewContent(
                from: frame,
                cropping: .top(match.overlapPixels)
            )
            segments.append(Segment(image: newContent))
        case .upward:
            newContent = try Self.copyNewContent(
                from: frame,
                cropping: .bottom(match.overlapPixels)
            )
            segments.insert(Segment(image: newContent), at: 0)
        }
        direction = match.direction
        lastAnalysis = nextAnalysis
        outputHeight = newHeight
        return LongScreenshotAppendResult(
            overlapPixels: match.overlapPixels,
            appendedPixels: appendedPixels,
            confidence: match.confidence,
            direction: match.direction
        )
    }

    public func render() throws -> CGImage {
        try Self.validateOutputSize(width: outputWidth, height: outputHeight, limits: limits)
        guard let context = CGContext(
            data: nil,
            width: outputWidth,
            height: outputHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            throw LongScreenshotStitchError.renderingFailed
        }

        context.interpolationQuality = .none

        var destinationY = 0
        for segment in segments {
            let visibleImage = segment.image
            let visibleHeight = visibleImage.height
            guard visibleHeight > 0 else {
                throw LongScreenshotStitchError.renderingFailed
            }
            context.draw(
                visibleImage,
                in: CGRect(
                    x: 0,
                    y: outputHeight - destinationY - visibleHeight,
                    width: visibleImage.width,
                    height: visibleImage.height
                )
            )
            destinationY += visibleHeight
        }

        guard destinationY == outputHeight, let result = context.makeImage() else {
            throw LongScreenshotStitchError.renderingFailed
        }
        return result
    }

    private enum CropSide {
        case top(Int)
        case bottom(Int)
    }

    private static func copyNewContent(
        from frame: CGImage,
        cropping: CropSide
    ) throws -> CGImage {
        let overlap: Int
        let sourceY: Int
        switch cropping {
        case let .top(pixels):
            overlap = pixels
            sourceY = pixels
        case let .bottom(pixels):
            overlap = pixels
            sourceY = 0
        }
        let visibleHeight = frame.height - overlap
        guard visibleHeight > 0,
              let cropped = frame.cropping(to: CGRect(
                  x: 0,
                  y: sourceY,
                  width: frame.width,
                  height: visibleHeight
              )),
              let context = CGContext(
                  data: nil,
                  width: frame.width,
                  height: visibleHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            throw LongScreenshotStitchError.renderingFailed
        }
        context.interpolationQuality = .none
        context.draw(
            cropped,
            in: CGRect(x: 0, y: 0, width: frame.width, height: visibleHeight)
        )
        guard let copy = context.makeImage() else {
            throw LongScreenshotStitchError.renderingFailed
        }
        return copy
    }

    private static func directionalMatch(
        previous: FrameAnalysis,
        next: FrameAnalysis,
        lockedDirection: LongScreenshotScrollDirection?,
        preferredDirection: LongScreenshotScrollDirection?,
        limits: LongScreenshotLimits
    ) throws -> (
        overlapPixels: Int,
        confidence: Double,
        direction: LongScreenshotScrollDirection
    ) {
        let downwardAttempt = overlapAttempt(
            previous: previous,
            next: next,
            limits: limits
        )
        let upwardAttempt = overlapAttempt(
            previous: next,
            next: previous,
            limits: limits
        )
        let downward = downwardAttempt.match
        let upward = upwardAttempt.match

        if let lockedDirection {
            let expected = lockedDirection == .downward ? downward : upward
            if let expected {
                return (expected.overlapPixels, expected.confidence, lockedDirection)
            }

            let expectedError = lockedDirection == .downward
                ? downwardAttempt.error
                : upwardAttempt.error
            if expectedError == .ambiguousOverlap {
                throw LongScreenshotStitchError.ambiguousOverlap
            }
            if (lockedDirection == .downward ? upward : downward) != nil {
                throw LongScreenshotStitchError.directionChanged
            }

            // The direction is already known, so preserve its actionable
            // matching failure instead of flattening ambiguity or poor image
            // quality into a generic "insufficient overlap" message.
            throw expectedError ?? LongScreenshotStitchError.insufficientOverlap
        }

        if let preferredDirection {
            let preferredAttempt = preferredDirection == .downward
                ? downwardAttempt
                : upwardAttempt
            let oppositeAttempt = preferredDirection == .downward
                ? upwardAttempt
                : downwardAttempt

            if let preferred = preferredAttempt.match {
                return (
                    preferred.overlapPixels,
                    preferred.confidence,
                    preferredDirection
                )
            }

            // Repeated rows in the observed scroll direction are not made
            // safe by an incidental reverse-direction match. Accepting that
            // match would prepend instead of append (or vice versa) and
            // silently corrupt the result.
            if preferredAttempt.error == .ambiguousOverlap {
                throw LongScreenshotStitchError.ambiguousOverlap
            }

            if let opposite = oppositeAttempt.match {
                let oppositeDirection: LongScreenshotScrollDirection =
                    preferredDirection == .downward ? .upward : .downward
                return (
                    opposite.overlapPixels,
                    opposite.confidence,
                    oppositeDirection
                )
            }

            throw actionableError(
                preferred: preferredAttempt.error,
                alternate: oppositeAttempt.error
            )
        }

        switch (downward, upward) {
        case let (downward?, nil):
            return (downward.overlapPixels, downward.confidence, .downward)
        case let (nil, upward?):
            return (upward.overlapPixels, upward.confidence, .upward)
        case let (downward?, upward?):
            let separation = abs(downward.meanDifference - upward.meanDifference)
            guard separation >= 0.006 else {
                throw LongScreenshotStitchError.ambiguousOverlap
            }
            if downward.meanDifference < upward.meanDifference {
                return (downward.overlapPixels, downward.confidence, .downward)
            }
            return (upward.overlapPixels, upward.confidence, .upward)
        case (nil, nil):
            throw actionableError(
                preferred: downwardAttempt.error,
                alternate: upwardAttempt.error
            )
        }
    }

    private static func overlapAttempt(
        previous: FrameAnalysis,
        next: FrameAnalysis,
        limits: LongScreenshotLimits
    ) -> OverlapAttempt {
        do {
            return OverlapAttempt(
                match: try findOverlap(previous: previous, next: next, limits: limits),
                error: nil
            )
        } catch let error as LongScreenshotStitchError {
            return OverlapAttempt(match: nil, error: error)
        } catch {
            return OverlapAttempt(match: nil, error: .insufficientOverlap)
        }
    }

    private static func actionableError(
        preferred: LongScreenshotStitchError?,
        alternate: LongScreenshotStitchError?
    ) -> LongScreenshotStitchError {
        if preferred == .ambiguousOverlap {
            return .ambiguousOverlap
        }
        if let preferred, case .lowConfidence = preferred {
            return preferred
        }
        if alternate == .ambiguousOverlap {
            return .ambiguousOverlap
        }
        if let alternate, case .lowConfidence = alternate {
            return alternate
        }
        return preferred ?? alternate ?? .insufficientOverlap
    }

    private static func validateOutputSize(
        width: Int,
        height: Int,
        limits: LongScreenshotLimits
    ) throws {
        guard height <= limits.maximumHeight else {
            throw LongScreenshotStitchError.exceedsHeightLimit(maximum: limits.maximumHeight)
        }
        let (pixelCount, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, pixelCount <= limits.maximumPixelCount else {
            throw LongScreenshotStitchError.exceedsPixelLimit(maximum: limits.maximumPixelCount)
        }
    }

    private static func makeAnalysis(
        for image: CGImage,
        sampleWidth requestedSampleWidth: Int
    ) throws -> FrameAnalysis {
        let sampleWidth = min(requestedSampleWidth, image.width)
        let (sampleCount, overflow) = sampleWidth.multipliedReportingOverflow(
            by: image.height
        )
        guard !overflow, sampleCount > 0 else {
            throw LongScreenshotStitchError.imageSamplingFailed
        }
        var luminance = [UInt8](repeating: 255, count: sampleCount)
        let createdContext = luminance.withUnsafeMutableBytes { bytes -> Bool in
            guard let baseAddress = bytes.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: sampleWidth,
                      height: image.height,
                      bitsPerComponent: 8,
                      bytesPerRow: sampleWidth,
                      space: CGColorSpaceCreateDeviceGray(),
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else {
                return false
            }
            context.interpolationQuality = .medium
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: sampleWidth, height: image.height))
            context.draw(
                image,
                in: CGRect(x: 0, y: 0, width: sampleWidth, height: image.height)
            )
            return true
        }
        guard createdContext else {
            throw LongScreenshotStitchError.imageSamplingFailed
        }
        var informativeRows: [Int] = []
        informativeRows.reserveCapacity(image.height / 2)
        luminance.withUnsafeBufferPointer { buffer in
            for row in 0..<image.height {
                let offset = row * sampleWidth
                var minimum = 255
                var maximum = 0
                var column = 0
                while column < sampleWidth {
                    let value = Int(buffer[offset + column])
                    if value < minimum { minimum = value }
                    if value > maximum { maximum = value }
                    column += 1
                }
                if maximum - minimum >= 6 {
                    informativeRows.append(row)
                }
            }
        }
        return FrameAnalysis(
            width: image.width,
            height: image.height,
            sampleWidth: sampleWidth,
            luminance: luminance,
            informativeRows: informativeRows
        )
    }

    private static func alignedDifference(
        _ first: FrameAnalysis,
        _ second: FrameAnalysis
    ) -> Double {
        guard first.width == second.width,
              first.height == second.height,
              first.sampleWidth == second.sampleWidth else {
            return 1
        }
        let rowCount = min(64, first.height)
        guard rowCount > 0 else { return 1 }
        var total = 0.0
        for index in 0..<rowCount {
            let row = evenlySpacedIndex(index, count: rowCount, upperBound: first.height)
            total += first.rowDifference(to: second, row: row, otherRow: row)
        }
        return total / Double(rowCount)
    }

    private static func findOverlap(
        previous: FrameAnalysis,
        next: FrameAnalysis,
        limits: LongScreenshotLimits
    ) throws -> OverlapMatch {
        let commonHeight = min(previous.height, next.height)
        let adaptiveMinimum = max(limits.minimumOverlapPixels, min(64, commonHeight / 30))
        let maximumOverlap = commonHeight - limits.minimumNewContentPixels
        guard adaptiveMinimum <= maximumOverlap else {
            throw LongScreenshotStitchError.insufficientOverlap
        }

        let staticMargins = detectStaticMargins(previous: previous, next: next)
        let frameHasContent = !previous.informativeRows.isEmpty || !next.informativeRows.isEmpty

        // Stage 1: Exhaustive 1px-resolution multi-row scan across every valid
        // overlap using up to 8 informative rows (~0.5–1.5ms even on tall
        // Retina frames). Never skips sharp 1px text/divider valleys and
        // ignores pure blank-on-blank slivers when the frame carries real
        // content.
        var coarseCandidates: [CoarseCandidate] = []
        coarseCandidates.reserveCapacity(maximumOverlap - adaptiveMinimum + 1)
        for overlap in adaptiveMinimum...maximumOverlap {
            let score = overlapDifference(
                previous: previous,
                next: next,
                overlap: overlap,
                maximumSampleRows: 8,
                staticMargins: staticMargins
            )
            if frameHasContent && score.informativeRowCount == 0 {
                continue
            }
            coarseCandidates.append(CoarseCandidate(overlap: overlap, score: score))
        }

        guard !coarseCandidates.isEmpty else {
            throw LongScreenshotStitchError.insufficientOverlap
        }

        // Select up to 16 well-separated valleys so one broad Retina
        // correlation basin cannot consume all refinement slots.
        let sortedCoarse = coarseCandidates.sorted { first, second in
            if abs(first.score.difference - second.score.difference) < 0.000_001 {
                return first.overlap > second.overlap
            }
            return first.score.difference < second.score.difference
        }
        let valleySeparation = max(6, min(14, commonHeight / 100))
        var selectedPeaks: [Int] = []
        selectedPeaks.reserveCapacity(16)
        for candidate in sortedCoarse {
            if selectedPeaks.allSatisfy({ abs($0 - candidate.overlap) >= valleySeparation }) {
                selectedPeaks.append(candidate.overlap)
                if selectedPeaks.count >= 16 {
                    break
                }
            }
        }

        // Stage 2: High-density 64-row verification around every selected peak
        // (and its immediate ±2px neighbors).
        var refinedByOverlap: [Int: OverlapScore] = [:]
        refinedByOverlap.reserveCapacity(selectedPeaks.count * 5)
        for peak in selectedPeaks {
            let lower = max(adaptiveMinimum, peak - 2)
            let upper = min(maximumOverlap, peak + 2)
            for candidateOverlap in lower...upper where refinedByOverlap[candidateOverlap] == nil {
                let score = overlapDifference(
                    previous: previous,
                    next: next,
                    overlap: candidateOverlap,
                    maximumSampleRows: 64,
                    staticMargins: staticMargins
                )
                if frameHasContent && score.informativeRowCount == 0 {
                    continue
                }
                refinedByOverlap[candidateOverlap] = score
            }
        }

        // Prefer the largest overlap when two offsets have the same score so
        // repeated table/list rows cannot make an arbitrary dictionary order
        // decide the seam.
        let ranked = refinedByOverlap
            .map { (overlap: $0.key, score: $0.value) }
            .sorted { first, second in
                if abs(first.score.difference - second.score.difference) < 0.000_001 {
                    if abs(first.score.fullDifference - second.score.fullDifference) < 0.000_001 {
                        return first.overlap > second.overlap
                    }
                    return first.score.fullDifference < second.score.fullDifference
                }
                return first.score.difference < second.score.difference
            }
        guard let best = ranked.first else {
            throw LongScreenshotStitchError.insufficientOverlap
        }

        var confidence = min(max(1 - best.score.difference, 0), 1)
        guard best.score.difference <= limits.maximumMeanDifference else {
            throw LongScreenshotStitchError.lowConfidence(confidence)
        }

        // Stage 3: Peak-width & sparse-content aware ambiguity check.
        // Ignore neighbors inside the same Retina anti-aliasing correlation
        // basin, and require a competing seam to be both close in absolute
        // difference AND comparable in relative error so sparse dark/light
        // pages with wide uniform backgrounds are not falsely rejected.
        let peakExclusionRadius = max(6, min(14, commonHeight / 100))
        if let runnerUp = ranked.dropFirst().first(where: {
            abs($0.overlap - best.overlap) >= peakExclusionRadius
        }) {
            let absoluteMargin = runnerUp.score.difference - best.score.difference
            let isRelativelyClose = best.score.difference <= 0.000_5
                ? runnerUp.score.difference < 0.001_5
                : runnerUp.score.difference < best.score.difference * 1.35
            if absoluteMargin < 0.006 && isRelativelyClose {
                if best.score.difference <= 0.015 {
                    throw LongScreenshotStitchError.ambiguousOverlap
                }
                confidence = min(confidence, 0.79)
                throw LongScreenshotStitchError.lowConfidence(confidence)
            }
        }

        return OverlapMatch(
            overlapPixels: best.overlap,
            confidence: confidence,
            meanDifference: best.score.difference
        )
    }

    /// Detects stationary top/bottom bands (e.g. sticky headers, toolbars, or
    /// input bars accidentally included in the capture region) so they do not
    /// skew overlap scoring while leaving clean scrolling regions untouched.
    private static func detectStaticMargins(
        previous: FrameAnalysis,
        next: FrameAnalysis
    ) -> StaticMargins {
        guard previous.height == next.height, previous.height >= 80 else {
            return StaticMargins(top: 0, bottom: 0)
        }
        let maxMargin = previous.height / 4
        let staticThreshold = 0.004

        var top = 0
        while top < maxMargin,
              previous.rowDifference(to: next, row: top, otherRow: top) <= staticThreshold {
            top += 1
        }

        var bottom = 0
        while bottom < maxMargin {
            let row = previous.height - 1 - bottom
            if previous.rowDifference(to: next, row: row, otherRow: row) <= staticThreshold {
                bottom += 1
            } else {
                break
            }
        }

        // Only treat small edges as static margins if the strip is substantial
        // (>= 8px) so single incidental matching rows don't trim clean frames.
        return StaticMargins(
            top: top >= 8 ? top : 0,
            bottom: bottom >= 8 ? bottom : 0
        )
    }

    private static func overlapDifference(
        previous: FrameAnalysis,
        next: FrameAnalysis,
        overlap: Int,
        maximumSampleRows: Int,
        staticMargins: StaticMargins
    ) -> OverlapScore {
        // Compute active interior range inside `[0 ..< overlap]` excluding any
        // stationary top band of `next` or bottom band of `previous`, as long
        // as at least half of the overlap remains available for matching.
        let lowerBound: Int
        let upperBound: Int
        let trimmedLower = staticMargins.top
        let trimmedUpper = overlap - staticMargins.bottom
        if trimmedUpper - trimmedLower >= max(12, overlap / 2) {
            lowerBound = trimmedLower
            upperBound = trimmedUpper
        } else {
            lowerBound = 0
            upperBound = overlap
        }

        let span = max(1, upperBound - lowerBound)
        let prevBase = previous.height - overlap
        let nextInfoRange = next.informativeRowIndexRange(in: lowerBound..<upperBound)
        let prevInfoRange = previous.informativeRowIndexRange(
            in: (prevBase + lowerBound)..<(prevBase + upperBound)
        )
        let informativeRowCount = nextInfoRange.count + prevInfoRange.count

        var rowDifferences: [Double] = []
        rowDifferences.reserveCapacity(maximumSampleRows)

        // Prioritize informative (non-blank) rows from BOTH frames so sparse
        // dark-mode / whitespace-heavy UIs compare actual text & graphics
        // rather than averaging blank background rows.
        let halfBudget = max(4, maximumSampleRows / 2)
        if !nextInfoRange.isEmpty {
            let count = min(halfBudget, nextInfoRange.count)
            for index in 0..<count {
                let infoIndex = nextInfoRange.lowerBound + evenlySpacedIndex(
                    index,
                    count: count,
                    upperBound: nextInfoRange.count
                )
                let nextRow = next.informativeRows[infoIndex]
                rowDifferences.append(
                    previous.rowDifference(to: next, row: prevBase + nextRow, otherRow: nextRow)
                )
            }
        }
        if !prevInfoRange.isEmpty {
            let count = min(halfBudget, prevInfoRange.count)
            for index in 0..<count {
                let infoIndex = prevInfoRange.lowerBound + evenlySpacedIndex(
                    index,
                    count: count,
                    upperBound: prevInfoRange.count
                )
                let prevRow = previous.informativeRows[infoIndex]
                let nextRow = prevRow - prevBase
                rowDifferences.append(
                    previous.rowDifference(to: next, row: prevRow, otherRow: nextRow)
                )
            }
        }

        // Only fall back to evenly spaced rows when the overlap has NO
        // informative rows at all (e.g. completely uniform solid-color frames).
        // Never dilute a few mismatching content rows with blank-on-blank rows.
        if rowDifferences.isEmpty {
            let fallbackCount = min(maximumSampleRows, span)
            for index in 0..<fallbackCount {
                let nextRow = lowerBound + evenlySpacedIndex(
                    index,
                    count: fallbackCount,
                    upperBound: span
                )
                rowDifferences.append(
                    previous.rowDifference(to: next, row: prevBase + nextRow, otherRow: nextRow)
                )
            }
        }

        guard !rowDifferences.isEmpty else {
            return OverlapScore(
                difference: 1,
                fullDifference: 1,
                informativeRowCount: informativeRowCount
            )
        }

        // Only trim the noisiest eighth (12.5%) when enough content rows are
        // present so a single mismatching row in a tiny overlap cannot be
        // discarded as noise. Retain the untrimmed mean as a tie-breaker so
        // pixel-exact alignment always beats a ±1px edge shift on solid boxes.
        rowDifferences.sort()
        let retainedCount = rowDifferences.count >= 8
            ? max(1, (rowDifferences.count * 7 + 4) / 8)
            : rowDifferences.count
        var trimmedSum = 0.0
        for index in 0..<retainedCount {
            trimmedSum += rowDifferences[index]
        }
        var fullSum = trimmedSum
        for index in retainedCount..<rowDifferences.count {
            fullSum += rowDifferences[index]
        }
        return OverlapScore(
            difference: trimmedSum / Double(retainedCount),
            fullDifference: fullSum / Double(rowDifferences.count),
            informativeRowCount: informativeRowCount
        )
    }

    private static func evenlySpacedIndex(
        _ index: Int,
        count: Int,
        upperBound: Int
    ) -> Int {
        guard count > 1, upperBound > 1 else { return 0 }
        return index * (upperBound - 1) / (count - 1)
    }
}
