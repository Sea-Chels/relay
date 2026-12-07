public enum Retry {
    /// Runs `operation`; if it throws, waits `pause`, runs `prepare`, and tries once more, throwing
    /// that second error if it fails too.
    public static func once<Value>(
        after pause: Duration,
        prepare: () async -> Void = {},
        isolation: isolated (any Actor)? = #isolation,
        _ operation: () async throws -> Value
    ) async throws -> Value {
        do {
            return try await operation()
        } catch {
            try await Task.sleep(for: pause)
            await prepare()
            return try await operation()
        }
    }
}
