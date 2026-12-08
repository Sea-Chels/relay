import Foundation

/// Just enough of the checkpoint's `tokenizer.json` (SentencePiece-style BPE with byte fallback) to turn
/// generated ids into text and to look up the prompt's special tokens.
struct Tokenizer {
    private let pieces: [Int: String]
    private let special: [String: Int]

    init(directory: URL) throws {
        struct File: Decodable {
            struct Model: Decodable { let vocab: [String: Int] }
            struct Added: Decodable { let id: Int; let content: String; let special: Bool }
            let model: Model
            let addedTokens: [Added]
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let file = try decoder.decode(File.self, from: Data(contentsOf: directory.appending(path: "tokenizer.json")))
        var pieces = Dictionary(uniqueKeysWithValues: file.model.vocab.map { ($1, $0) })
        var special: [String: Int] = [:]
        for token in file.addedTokens {
            if token.special { special[token.content] = token.id; pieces[token.id] = nil } else { pieces[token.id] = token.content }
        }
        self.pieces = pieces
        self.special = special
    }

    struct UnknownToken: Error { let token: String }

    func specialID(_ token: String) throws -> Int {
        guard let id = special[token] else { throw UnknownToken(token: token) }
        return id
    }

    /// Special tokens are skipped; `<0xNN>` pieces are raw UTF-8 bytes.
    func decode(_ ids: [Int]) -> String {
        var bytes: [UInt8] = []
        for id in ids {
            guard let piece = pieces[id] else { continue }
            if piece.count == 6, piece.hasPrefix("<0x"), piece.hasSuffix(">"), let byte = UInt8(piece.dropFirst(3).prefix(2), radix: 16) {
                bytes.append(byte)
            } else {
                bytes.append(contentsOf: piece.replacingOccurrences(of: "\u{2581}", with: " ").utf8)
            }
        }
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
