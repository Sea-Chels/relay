public struct MissingValueError: Error, CustomStringConvertible {
    public let what: String
    public var description: String { "Missing required value: \(what)" }
}

/// Unwraps a value that should always be present, failing loudly with a named error instead of `!`.
public func must<T>(_ value: T?, _ what: @autoclosure () -> String) throws -> T {
    guard let value else { throw MissingValueError(what: what()) }
    return value
}
