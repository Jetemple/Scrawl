/// Runs `work`, and runs it once more if it fails.
///
/// macOS can turn a model request away while other work keeps the Neural Engine busy, and the same
/// request often works a moment later. Cancelled work is not repeated.
func tryingTwice<Output>(
    _ work: () async throws -> Output,
    beforeSecondTry: (Error) async -> Void
) async throws -> Output {
    do {
        return try await work()
    } catch let error as CancellationError {
        throw error
    } catch {
        await beforeSecondTry(error)
        return try await work()
    }
}
