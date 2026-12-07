extension Sequence where Element: Equatable {
    /// Each element once, at its first position.
    public func removingDuplicates() -> [Element] {
        reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
