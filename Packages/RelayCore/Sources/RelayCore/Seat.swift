/// The two halves of the split screen.
public enum Seat: String, CaseIterable, Codable, Sendable {
    /// The phone's owner: bottom half, upright.
    case near
    /// The person across the table: top half, drawn upside down.
    case far

    public var opposite: Seat { self == .near ? .far : .near }
}

public struct SeatLanguages: Codable, Equatable, Sendable {
    public var near: LanguageID
    public var far: LanguageID

    public static let initial = SeatLanguages(near: .english, far: .korean)

    public init(near: LanguageID, far: LanguageID) {
        self.near = near
        self.far = far
    }

    public subscript(seat: Seat) -> LanguageID {
        get { seat == .near ? near : far }
        set {
            switch seat {
            case .near: near = newValue
            case .far: far = newValue
            }
        }
    }

    public var all: [LanguageID] { Seat.allCases.map { self[$0] } }

    /// The seat whose reader speaks `language`, preferring the near seat when both do.
    public func seat(for language: LanguageID) -> Seat? {
        Seat.allCases.first { self[$0] == language }
    }
}
