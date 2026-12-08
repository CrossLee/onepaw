import Foundation
import Testing
@preconcurrency import Translation
@testable import CrossToolApp

@available(macOS 15.0, *)
@MainActor
@Test func translationModelRejectsLateResponsesAndKeepsTheLatestRequest() throws {
    let suiteName = "translation-model-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let model = TranslationFeatureModel(defaults: defaults)
    let english = Locale.Language(identifier: "en")
    let chinese = Locale.Language(identifier: "zh-Hans")
    model.selectTargetLanguage(english)
    model.updateInput("第一段")
    #expect(model.beginTranslation())
    let firstRequest = try #require(model.currentRequest())

    model.updateInput("第二段")
    #expect(model.beginTranslation())
    let secondRequest = try #require(model.currentRequest())
    #expect(firstRequest.id != secondRequest.id)
    #expect(!model.isCurrentRequest(firstRequest.id))
    #expect(model.isCurrentRequest(secondRequest.id))

    model.complete(
        TranslationSession.Response(
            sourceLanguage: chinese,
            targetLanguage: english,
            sourceText: "第一段",
            targetText: "First"
        ),
        requestID: firstRequest.id
    )
    #expect(model.outputText.isEmpty)
    #expect(model.currentRequest()?.id == secondRequest.id)

    model.complete(
        TranslationSession.Response(
            sourceLanguage: chinese,
            targetLanguage: english,
            sourceText: "第二段",
            targetText: "Second"
        ),
        requestID: secondRequest.id
    )
    #expect(model.outputText == "Second")
    #expect(model.history.count == 1)
}

@available(macOS 15.0, *)
@MainActor
@Test func translationHistoryPersistsLocallyAndCapsAtOneHundredItems() throws {
    let suiteName = "translation-history-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let english = Locale.Language(identifier: "en")
    let chinese = Locale.Language(identifier: "zh-Hans")
    let model = TranslationFeatureModel(defaults: defaults)
    model.selectTargetLanguage(english)

    for index in 0 ... TranslationFeatureModel.maximumHistoryCount {
        let source = "原文 \(index)"
        model.updateInput(source)
        #expect(model.beginTranslation())
        let request = try #require(model.currentRequest())
        model.complete(
            TranslationSession.Response(
                sourceLanguage: chinese,
                targetLanguage: english,
                sourceText: source,
                targetText: "Result \(index)"
            ),
            requestID: request.id
        )
    }

    #expect(model.history.count == TranslationFeatureModel.maximumHistoryCount)
    #expect(model.history.first?.translatedText == "Result 100")
    #expect(model.history.last?.translatedText == "Result 1")

    let restored = TranslationFeatureModel(defaults: defaults)
    #expect(restored.history == model.history)
}

@Test func translationPairValidationRejectsLateResults() throws {
    let chineseToEnglish = TranslationLanguagePair(
        source: Locale.Language(identifier: "zh-Hans"),
        target: Locale.Language(identifier: "en")
    )
    let englishToJapanese = TranslationLanguagePair(
        source: Locale.Language(identifier: "en"),
        target: Locale.Language(identifier: "ja")
    )

    var state = TranslationPairValidationState()
    let firstRequestCandidate = state.beginChecking(chineseToEnglish)
    let firstRequest = try #require(firstRequestCandidate)
    let secondRequestCandidate = state.beginChecking(englishToJapanese)
    let secondRequest = try #require(secondRequestCandidate)

    let acceptedLateResult = state.apply(.unsupported, requestID: firstRequest)
    #expect(!acceptedLateResult)
    #expect(state.pair == englishToJapanese)
    #expect(state.status == .checking)

    let acceptedLatestResult = state.apply(.supported, requestID: secondRequest)
    #expect(acceptedLatestResult)
    #expect(state.pair == englishToJapanese)
    #expect(state.status == .supported)
}

@available(macOS 15.0, *)
@MainActor
@Test func unsupportedExplicitLanguagePairDisablesTranslation() async throws {
    let suiteName = "translation-pair-unsupported-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let model = TranslationFeatureModel(
        defaults: defaults,
        pairAvailabilityLoader: { _, _ in .unsupported }
    )
    model.selectTargetLanguage(Locale.Language(identifier: "en"))
    model.selectSourceLanguage(Locale.Language(identifier: "zh-Hans"))
    model.updateInput("需要翻译的文字")

    await model.waitForCurrentPairValidation()

    #expect(model.pairValidationState.status == .unsupported)
    #expect(model.pairValidationMessage?.contains("暂不支持") == true)
    #expect(!model.canTranslate)
    #expect(!model.beginTranslation())
}

@available(macOS 15.0, *)
@MainActor
@Test func supportedLanguageLoadingCanRetryAfterAnEmptyResult() async throws {
    let suiteName = "translation-language-retry-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let english = Locale.Language(identifier: "en")
    let chinese = Locale.Language(identifier: "zh-Hans")
    var loadCount = 0
    let model = TranslationFeatureModel(
        defaults: defaults,
        supportedLanguageLoader: {
            loadCount += 1
            return loadCount == 1 ? [] : [english, chinese]
        }
    )

    await model.loadSupportedLanguagesIfNeeded()
    #expect(model.supportedLanguages.isEmpty)
    #expect(model.canRetryLanguageLoading)
    #expect(model.feedback?.message.contains("重试") == true)

    await model.loadSupportedLanguagesIfNeeded()
    #expect(model.supportedLanguages.count == 2)
    #expect(!model.canRetryLanguageLoading)
    #expect(model.feedback == nil)
    #expect(loadCount == 2)
}

@available(macOS 15.0, *)
@MainActor
@Test func typingChineseOrEnglishAutoSwitchesBidirectionalTargetWhileRespectingCustomLanguages() async throws {
    let suiteName = "translation-auto-zh-en-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let zh = Locale.Language(identifier: "zh-Hans")
    let en = Locale.Language(identifier: "en")
    let ja = Locale.Language(identifier: "ja")

    let model = TranslationFeatureModel(
        defaults: defaults,
        supportedLanguageLoader: { [zh, en, ja] },
        pairAvailabilityLoader: { _, _ in .supported }
    )
    await model.loadSupportedLanguagesIfNeeded()

    // Typing Chinese automatically sets target to English
    model.updateInput("一镜到底")
    #expect(model.detectedSourceLanguage?.isEquivalent(to: zh) == true)
    #expect(model.targetLanguage?.isEquivalent(to: en) == true)

    // Typing English automatically flips target to Simplified Chinese
    model.updateInput("ephemeral")
    #expect(model.detectedSourceLanguage?.isEquivalent(to: en) == true)
    #expect(model.targetLanguage?.isEquivalent(to: zh) == true)

    // Explicit Japanese target is preserved and not overridden
    model.selectTargetLanguage(ja)
    model.updateInput("hello world")
    #expect(model.targetLanguage?.isEquivalent(to: ja) == true)
}

@available(macOS 15.0, *)
@MainActor
@Test func translationHistoryPaginatesAndClampsAcrossNavigationInsertDeleteAndClear() throws {
    let suiteName = "translation-history-pagination-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let english = Locale.Language(identifier: "en")
    let chinese = Locale.Language(identifier: "zh-Hans")
    let model = TranslationFeatureModel(defaults: defaults, historyPageSize: 10)
    model.selectTargetLanguage(english)

    #expect(model.historyCurrentPage == 1)
    #expect(model.historyTotalPages == 1)
    #expect(!model.hasMultipleHistoryPages)
    #expect(model.currentHistoryPageItems.isEmpty)
    #expect(model.historyPageItemRange == nil)

    // Populate 21 items so page 1 has 10, page 2 has 10, page 3 has 1 (oldest item = 1, newest = 21).
    for index in 1 ... 21 {
        let source = "原文 \(index)"
        model.updateInput(source)
        #expect(model.beginTranslation())
        let request = try #require(model.currentRequest())
        model.complete(
            TranslationSession.Response(
                sourceLanguage: chinese,
                targetLanguage: english,
                sourceText: source,
                targetText: "Result \(index)"
            ),
            requestID: request.id
        )
    }

    #expect(model.history.count == 21)
    #expect(model.historyTotalPages == 3)
    #expect(model.hasMultipleHistoryPages)
    #expect(model.historyCurrentPage == 1)
    #expect(!model.canGoToPreviousHistoryPage)
    #expect(model.canGoToNextHistoryPage)
    #expect(model.currentHistoryPageItems.count == 10)
    #expect(model.currentHistoryPageItems.first?.translatedText == "Result 21")
    #expect(model.currentHistoryPageItems.last?.translatedText == "Result 12")
    #expect(model.historyPageItemRange == 1 ... 10)

    // Navigate to page 2
    model.goToNextHistoryPage()
    #expect(model.historyCurrentPage == 2)
    #expect(model.canGoToPreviousHistoryPage)
    #expect(model.canGoToNextHistoryPage)
    #expect(model.currentHistoryPageItems.count == 10)
    #expect(model.currentHistoryPageItems.first?.translatedText == "Result 11")
    #expect(model.currentHistoryPageItems.last?.translatedText == "Result 2")
    #expect(model.historyPageItemRange == 11 ... 20)

    // Navigate to last page (only 1 item) and verify clamping above/below bounds
    model.goToHistoryPage(99)
    #expect(model.historyCurrentPage == 3)
    #expect(!model.canGoToNextHistoryPage)
    #expect(model.currentHistoryPageItems.count == 1)
    #expect(model.currentHistoryPageItems.first?.translatedText == "Result 1")
    #expect(model.historyPageItemRange == 21 ... 21)

    // Deleting the sole item on page 3 clamps back to page 2
    let lastItemID = try #require(model.currentHistoryPageItems.first?.id)
    model.deleteHistoryItem(lastItemID)
    #expect(model.history.count == 20)
    #expect(model.historyTotalPages == 2)
    #expect(model.historyCurrentPage == 2)
    #expect(model.currentHistoryPageItems.count == 10)
    #expect(model.historyPageItemRange == 11 ... 20)

    // Completing a new translation resets back to page 1 so the newest result is visible
    model.updateInput("新的一条")
    #expect(model.beginTranslation())
    let newestRequest = try #require(model.currentRequest())
    model.complete(
        TranslationSession.Response(
            sourceLanguage: chinese,
            targetLanguage: english,
            sourceText: "新的一条",
            targetText: "Newest"
        ),
        requestID: newestRequest.id
    )
    #expect(model.historyCurrentPage == 1)
    #expect(model.currentHistoryPageItems.first?.translatedText == "Newest")

    // Going to page 2 then clearing resets to page 1
    model.goToHistoryPage(2)
    #expect(model.historyCurrentPage == 2)
    model.clearHistory()
    #expect(model.history.isEmpty)
    #expect(model.historyCurrentPage == 1)
    #expect(model.historyTotalPages == 1)
    #expect(model.currentHistoryPageItems.isEmpty)
}

@Test func translationHistoryPaginationTokensCompactLargePageCounts() {
    #expect(
        TranslationHistoryPaginationToken.tokens(currentPage: 1, totalPages: 5)
            == [.page(1), .page(2), .page(3), .page(4), .page(5)]
    )
    #expect(
        TranslationHistoryPaginationToken.tokens(currentPage: 1, totalPages: 10)
            == [.page(1), .page(2), .page(3), .page(4), .ellipsis(1), .page(10)]
    )
    #expect(
        TranslationHistoryPaginationToken.tokens(currentPage: 5, totalPages: 10)
            == [.page(1), .ellipsis(1), .page(4), .page(5), .page(6), .ellipsis(2), .page(10)]
    )
    #expect(
        TranslationHistoryPaginationToken.tokens(currentPage: 9, totalPages: 10)
            == [.page(1), .ellipsis(1), .page(7), .page(8), .page(9), .page(10)]
    )
}
