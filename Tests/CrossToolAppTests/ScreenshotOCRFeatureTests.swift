import Foundation
import ImageIO
@testable import CrossToolApp
import Testing

@Suite("Screenshot OCR feature")
struct ScreenshotOCRFeatureTests {
    @Test("Very tall screenshots use overlapping bounded tiles")
    func longScreenshotTilePlan() throws {
        let plans = ScreenshotOCRTilePlanner.plans(imageHeight: 20_000)

        #expect(plans.count == 6)
        #expect(plans.first == ScreenshotOCRTilePlan(top: 0, height: 4_096))
        #expect(plans.last?.bottom == 20_000)
        for pair in zip(plans, plans.dropFirst()) {
            #expect(pair.0.bottom - pair.1.top == 256)
            #expect(pair.0.height <= 4_096)
            #expect(pair.1.height <= 4_096)
        }

        let ordinary = ScreenshotOCRTilePlanner.plans(imageHeight: 2_234)
        #expect(ordinary == [ScreenshotOCRTilePlan(top: 0, height: 2_234)])
    }

    @Test("Overlapping tile observations are merged without dropping repeated later text")
    func seamDeduplication() throws {
        let firstTile = fragment(
            text: "跨接缝文字",
            tileIndex: 0,
            top: 3_930,
            bottom: 3_970,
            minX: 100,
            maxX: 420,
            confidence: 0.91,
            edgeDistance: 146
        )
        let driftedSecondTile = fragment(
            text: "跨接缝文字",
            tileIndex: 1,
            top: 3_940,
            bottom: 3_982,
            minX: 104,
            maxX: 416,
            confidence: 0.96,
            edgeDistance: 121
        )
        let realRepeatedLine = fragment(
            text: "跨接缝文字",
            tileIndex: 1,
            top: 4_180,
            bottom: 4_220,
            minX: 100,
            maxX: 420,
            confidence: 0.90,
            edgeDistance: 360
        )

        let output = ScreenshotOCRTextLayout.deduplicated([
            driftedSecondTile,
            realRepeatedLine,
            firstTile
        ])

        #expect(output.count == 2)
        #expect(output.contains(firstTile))
        #expect(!output.contains(driftedSecondTile))
        #expect(output.contains(realRepeatedLine))
    }

    @Test("Fragments are returned top to bottom and left to right")
    func readingOrder() {
        let output = ScreenshotOCRTextLayout.text(from: [
            fragment(text: "Next", tileIndex: 0, top: 160, bottom: 180, minX: 80, maxX: 150),
            fragment(text: "世界", tileIndex: 0, top: 101, bottom: 122, minX: 250, maxX: 320),
            fragment(text: "Hello", tileIndex: 0, top: 100, bottom: 120, minX: 80, maxX: 180)
        ])

        #expect(output == "Hello 世界\nNext")
    }

    @Test("Cancellation reaches an installed request and is idempotent")
    func requestCancellationBox() {
        let installedRequest = RecordingOCRCancellationRequest()
        let installedBox = ScreenshotOCRRequestCancellationBox()
        installedBox.install(installedRequest)
        installedBox.cancel()
        installedBox.cancel()
        #expect(installedRequest.cancelCount == 1)

        let lateRequest = RecordingOCRCancellationRequest()
        let cancelledFirstBox = ScreenshotOCRRequestCancellationBox()
        cancelledFirstBox.cancel()
        cancelledFirstBox.install(lateRequest)
        #expect(lateRequest.cancelCount == 1)
    }

    @Test("Automatic failure falls back to CPU and keeps CPU mode sticky")
    func automaticFailureFallsBackAndStaysOnCPU() async throws {
        let image = try existingChineseFixtureImage()
        let runner = ScriptedOCRAttemptRunner(outcomes: [
            .failure(domain: "com.apple.e5rt", code: 13, message: "compute path unavailable"),
            .text("CPU 识别成功"),
            .text("继续使用 CPU")
        ])
        let recognizer = VisionScreenshotTextRecognizer(
            runner: runner,
            coordinator: ScreenshotOCRExecutionCoordinator()
        )

        let first = try await recognizer.recognizeText(in: image)
        let second = try await recognizer.recognizeText(in: image)

        #expect(first == "CPU 识别成功")
        #expect(second == "继续使用 CPU")
        #expect(await runner.recordedModes() == [
            ScreenshotOCRAttemptMode.automatic,
            .cpuFallback,
            .cpuFallback
        ])
    }

    @Test("Cancellation never starts the CPU fallback")
    func cancellationDoesNotFallback() async throws {
        let image = try existingChineseFixtureImage()
        let runner = ScriptedOCRAttemptRunner(outcomes: [
            .cancellation,
            .text("不应该执行")
        ])
        let recognizer = VisionScreenshotTextRecognizer(
            runner: runner,
            coordinator: ScreenshotOCRExecutionCoordinator()
        )

        await #expect(throws: CancellationError.self) {
            try await recognizer.recognizeText(in: image)
        }
        #expect(await runner.recordedModes() == [.automatic])
    }

    @Test("Both attempt failures retain their error snapshots")
    func bothAttemptFailuresRetainDiagnostics() async throws {
        let image = try existingChineseFixtureImage()
        let runner = ScriptedOCRAttemptRunner(outcomes: [
            .failure(domain: "Vision.Primary", code: 13, message: "automatic failed"),
            .failure(domain: "Vision.CPU", code: 27, message: "fallback failed")
        ])
        let recognizer = VisionScreenshotTextRecognizer(
            runner: runner,
            coordinator: ScreenshotOCRExecutionCoordinator()
        )

        do {
            _ = try await recognizer.recognizeText(in: image)
            Issue.record("Expected both OCR attempts to fail")
        } catch let error as ScreenshotTextRecognitionError {
            guard case .attemptsFailed(let primary, let fallback) = error else {
                Issue.record("Expected attemptsFailed, got \(error)")
                return
            }
            let primaryEntry = try #require(primary.entries.first)
            let fallbackEntry = try #require(fallback.entries.first)
            #expect(primaryEntry.domain == "Vision.Primary")
            #expect(primaryEntry.code == 13)
            #expect(primaryEntry.message == "automatic failed")
            #expect(fallbackEntry.domain == "Vision.CPU")
            #expect(fallbackEntry.code == 27)
            #expect(fallbackEntry.message == "fallback failed")
        } catch {
            Issue.record("Expected ScreenshotTextRecognitionError, got \(error)")
        }

        #expect(await runner.recordedModes() == [.automatic, .cpuFallback])
    }

    @Test("Coordinator serializes work across separate recognizers")
    func coordinatorSerializesAcrossRecognizerInstances() async throws {
        let image = try existingChineseFixtureImage()
        let runner = BlockingOCRAttemptRunner()
        let coordinator = ScreenshotOCRExecutionCoordinator()
        let firstRecognizer = VisionScreenshotTextRecognizer(
            runner: runner,
            coordinator: coordinator
        )
        let secondRecognizer = VisionScreenshotTextRecognizer(
            runner: runner,
            coordinator: coordinator
        )

        let firstTask = Task {
            try await firstRecognizer.recognizeText(in: image)
        }
        var secondTask: Task<String, Error>?

        do {
            try #require(await waitUntil {
                await runner.startedCount() == 1
            })

            let launchedSecondTask = Task {
                try await secondRecognizer.recognizeText(in: image)
            }
            secondTask = launchedSecondTask
            try #require(await waitUntil {
                coordinator.pendingRequestCount() == 1
            })

            #expect(await runner.startedCount() == 1)
            #expect(await runner.maximumConcurrentCount() == 1)

            await runner.complete(call: 0, with: "first")
            try #require(await waitUntil {
                await runner.startedCount() == 2
            })
            await runner.complete(call: 1, with: "second")

            #expect(try await taskValue(firstTask, named: "first OCR") == "first")
            #expect(try await taskValue(launchedSecondTask, named: "second OCR") == "second")
            #expect(await runner.maximumConcurrentCount() == 1)
        } catch {
            await cancelAndDrain(
                tasks: [firstTask] + (secondTask.map { [$0] } ?? []),
                runner: runner
            )
            throw error
        }
    }

    @Test("Cancelling queued OCR removes it immediately without entering the runner")
    func queuedCancellationIsImmediate() async throws {
        let image = try existingChineseFixtureImage()
        let runner = BlockingOCRAttemptRunner()
        let coordinator = ScreenshotOCRExecutionCoordinator()
        let firstRecognizer = VisionScreenshotTextRecognizer(
            runner: runner,
            coordinator: coordinator
        )
        let queuedRecognizer = VisionScreenshotTextRecognizer(
            runner: runner,
            coordinator: coordinator
        )

        let firstTask = Task {
            try await firstRecognizer.recognizeText(in: image)
        }
        var queuedTask: Task<String, Error>?

        do {
            try #require(await waitUntil { await runner.startedCount() == 1 })

            let launchedQueuedTask = Task {
                try await queuedRecognizer.recognizeText(in: image)
            }
            queuedTask = launchedQueuedTask
            try #require(await waitUntil {
                coordinator.pendingRequestCount() == 1
            })

            launchedQueuedTask.cancel()

            // The first OCR call is still blocked. Cancellation therefore can
            // only finish here if the queued continuation is removed/resumed.
            await #expect(throws: CancellationError.self) {
                try await taskValue(launchedQueuedTask, named: "queued OCR cancellation")
            }
            #expect(coordinator.pendingRequestCount() == 0)
            #expect(await runner.startedCount() == 1)

            await runner.complete(call: 0, with: "first")
            #expect(try await taskValue(firstTask, named: "first OCR") == "first")
            #expect(await runner.startedCount() == 1)
            #expect(await runner.maximumConcurrentCount() == 1)
        } catch {
            await cancelAndDrain(
                tasks: [firstTask] + (queuedTask.map { [$0] } ?? []),
                runner: runner
            )
            throw error
        }
    }

    @Test("Existing Chinese screenshot is recognized with the CPU fallback")
    func existingChineseFixtureCPURecognitionSmoke() async throws {
        let image = try existingChineseFixtureImage()
        let text = try await VisionScreenshotOCRAttemptRunner().recognizeText(
            in: image,
            mode: .cpuFallback
        )

        #expect(text.contains("截图"))
    }

    private func fragment(
        text: String,
        tileIndex: Int,
        top: Double,
        bottom: Double,
        minX: Double,
        maxX: Double,
        confidence: Float = 0.9,
        edgeDistance: Double = 100
    ) -> ScreenshotOCRFragment {
        ScreenshotOCRFragment(
            text: text,
            tileIndex: tileIndex,
            top: top,
            bottom: bottom,
            minX: minX,
            maxX: maxX,
            confidence: confidence,
            edgeDistance: edgeDistance
        )
    }

    private func existingChineseFixtureImage() throws -> CGImage {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixtureURL = repositoryRoot
            .appendingPathComponent("docs/assets/macos-capture.jpg")
        let source = try #require(CGImageSourceCreateWithURL(fixtureURL as CFURL, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        pollInterval: Duration = .milliseconds(5),
        _ condition: () async -> Bool
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)

        repeat {
            if await condition() { return true }
            guard !Task.isCancelled, clock.now < deadline else { return false }
            try? await clock.sleep(for: pollInterval)
        } while clock.now < deadline

        return await condition()
    }

    private func taskValue<T: Sendable>(
        _ task: Task<T, Error>,
        named name: String,
        timeout: Duration = .seconds(2)
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await task.value
            }
            group.addTask {
                try await ContinuousClock().sleep(for: timeout)
                task.cancel()
                throw OCRAsyncTestError.timedOut(name)
            }

            defer { group.cancelAll() }
            let result = try await group.next()
            return try #require(result)
        }
    }

    private func cancelAndDrain(
        tasks: [Task<String, Error>],
        runner: BlockingOCRAttemptRunner
    ) async {
        tasks.forEach { $0.cancel() }
        await runner.cancelAll()
        for task in tasks {
            _ = try? await taskValue(
                task,
                named: "OCR test cleanup",
                timeout: .seconds(1)
            )
        }
    }
}

private enum OCRAsyncTestError: Error {
    case timedOut(String)
}

private actor ScriptedOCRAttemptRunner: ScreenshotOCRAttemptRunning {
    enum Outcome: Sendable {
        case text(String)
        case failure(domain: String, code: Int, message: String)
        case cancellation
    }

    private var outcomes: [Outcome]
    private var modes: [ScreenshotOCRAttemptMode] = []

    init(outcomes: [Outcome]) {
        self.outcomes = outcomes
    }

    func recognizeText(
        in image: CGImage,
        mode: ScreenshotOCRAttemptMode
    ) async throws -> String {
        modes.append(mode)
        let outcome = outcomes.isEmpty ? .text("") : outcomes.removeFirst()
        switch outcome {
        case .text(let text):
            return text
        case .failure(let domain, let code, let message):
            throw NSError(
                domain: domain,
                code: code,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        case .cancellation:
            throw CancellationError()
        }
    }

    func recordedModes() -> [ScreenshotOCRAttemptMode] {
        modes
    }
}

private actor BlockingOCRAttemptRunner: ScreenshotOCRAttemptRunning {
    private var callCount = 0
    private var concurrentCount = 0
    private var maximumConcurrent = 0
    private var continuations: [Int: CheckedContinuation<String, Error>] = [:]
    private var cancelledCalls: Set<Int> = []
    private var activeCalls: Set<Int> = []

    func recognizeText(
        in image: CGImage,
        mode: ScreenshotOCRAttemptMode
    ) async throws -> String {
        let call = callCount
        callCount += 1
        concurrentCount += 1
        maximumConcurrent = max(maximumConcurrent, concurrentCount)
        activeCalls.insert(call)
        defer {
            concurrentCount -= 1
            activeCalls.remove(call)
            cancelledCalls.remove(call)
        }

        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled || cancelledCalls.remove(call) != nil {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuations[call] = continuation
                }
            }
        }, onCancel: {
            Task { await self.cancel(call: call) }
        })
    }

    func startedCount() -> Int {
        callCount
    }

    func maximumConcurrentCount() -> Int {
        maximumConcurrent
    }

    func complete(call: Int, with text: String) {
        cancelledCalls.remove(call)
        continuations.removeValue(forKey: call)?.resume(returning: text)
    }

    func cancelAll() {
        let pending = Array(continuations.values)
        continuations.removeAll()
        cancelledCalls.formUnion(activeCalls)
        for continuation in pending {
            continuation.resume(throwing: CancellationError())
        }
    }

    private func cancel(call: Int) {
        guard activeCalls.contains(call) else { return }
        guard let continuation = continuations.removeValue(forKey: call) else {
            cancelledCalls.insert(call)
            return
        }
        continuation.resume(throwing: CancellationError())
    }
}

private final class RecordingOCRCancellationRequest: ScreenshotOCRCancellationRequest,
    @unchecked Sendable {
    private let lock = NSLock()
    private var storedCancelCount = 0

    var cancelCount: Int {
        lock.withLock { storedCancelCount }
    }

    func cancel() {
        lock.withLock {
            storedCancelCount += 1
        }
    }
}
