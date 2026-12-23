import Synchronization

/// The ChatGPT plan's faster speed. An account that is refused it is asked again at the standard speed, and only so from then on.
final class FastTier: Sendable {
    struct Refused: Error {}
    static let shared = FastTier()
    private let refused = Mutex(false)

    func ask(_ tier: String, send: (String) async throws -> Void) async throws {
        guard !tier.isEmpty, !refused.withLock({ $0 }) else { return try await send("") }
        do { try await send(tier) } catch is Refused {
            refused.withLock { $0 = true }
            Marks.remark("fast speed refused")
            try await send("")
        }
    }
}
