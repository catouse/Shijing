import Foundation

struct WordPiece: Sendable {
    private let vocab: [String: Int64]
    private static let special = ["[PAD]", "[UNK]", "[CLS]", "[SEP]", "[MASK]"]

    init(vocabURL: URL) throws {
        // U+2028 is itself a vocabulary entry, so only LF separates rows.
        let rows = try String(contentsOf: vocabURL, encoding: .utf8).components(separatedBy: "\n")
        var ids: [String: Int64] = [:]
        for (i, token) in rows.enumerated() where !token.isEmpty { ids[token] = Int64(i) }
        guard Self.special.map({ ids[$0] }) == [0, 100, 101, 102, 103] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        vocab = ids
    }

    private func pieces(_ word: String) -> [Int64] {
        let normalized = word.lowercased().decomposedStringWithCanonicalMapping
        let chars = normalized.unicodeScalars.filter { $0.properties.generalCategory != .nonspacingMark }
        guard chars.count <= 100 else { return [100] }
        var result: [Int64] = []
        var start = chars.startIndex
        while start < chars.endIndex {
            var end = chars.endIndex
            let prefix = start == chars.startIndex ? "" : "##"
            while start < end, vocab[prefix + String(chars[start..<end])] == nil {
                end = chars.index(before: end)
            }
            guard start < end, let id = vocab[prefix + String(chars[start..<end])] else { return [100] }
            result.append(id)
            start = end
        }
        return result
    }

    func encode(_ text: String) -> [Int64] {
        var ids: [Int64] = [101]
        var word = ""
        func flush() {
            guard !word.isEmpty else { return }
            ids += pieces(word)
            word = ""
        }
        var rest = text.unicodeScalars[...]
        while ids.count < 51, let c = rest.first {
            if c == "[", let token = Self.special.first(where: { rest.starts(with: $0.unicodeScalars) }) {
                flush()
                ids.append(vocab[token]!)
                rest = rest.dropFirst(token.count)
                continue
            }
            rest = rest.dropFirst()
            if c.properties.isWhitespace { flush(); continue }
            switch c.properties.generalCategory {
            case .control, .format, .privateUse, .unassigned: continue
            default: break
            }
            if c.value == 0xfffd { continue }
            switch c.value {
            case 33...47, 58...64, 91...96, 123...126,
                 0x3400...0x4dbf, 0x4e00...0x9fff, 0xf900...0xfaff,
                 0x20000...0x2a6df, 0x2a700...0x2b73f, 0x2b740...0x2b81f,
                 0x2b820...0x2ceaf, 0x2f800...0x2fa1f:
                break
            default:
                if !CharacterSet.punctuationCharacters.contains(c) {
                    word.unicodeScalars.append(c)
                    continue
                }
            }
            flush()
            ids.append(vocab[String(c)] ?? 100)
        }
        flush()
        return Array(ids.prefix(51)) + [102]
    }
}
