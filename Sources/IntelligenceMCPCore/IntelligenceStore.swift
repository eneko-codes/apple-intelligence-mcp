import Foundation

public protocol IntelligenceStore: Sendable {
    func status() -> ModelStatus

    func supportedLanguages() -> [LanguageRecord]

    func supportsLocale(identifier: String) -> Bool

    func respond(_ request: TextRequest, budget: Duration) async throws -> GenerationResult

    func respond(_ request: SchemaRequest, budget: Duration) async throws -> GenerationResult

    func countTokens(_ request: TokenCountRequest) async throws -> TokenCounts

    func logFeedback(_ request: FeedbackRequest) async throws -> FeedbackReceipt
}
