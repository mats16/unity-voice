import Foundation

public struct VoiceError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ text: String) { errorDescription = text }
}
