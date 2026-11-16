import Foundation

enum ItemDictation {
    static func vocabulary(current: String, recent: some Sequence<String>) -> [String] {
        var seen = Set<String>()
        var terms: [String] = []
        func append(_ text: String) {
            let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...60).contains(term.count), term.rangeOfCharacter(from: .controlCharacters) == nil,
                  seen.insert(VoiceCommand.key(term)).inserted else { return }
            terms.append(term)
        }
        append(current)
        for name in recent {
            append(name)
            if terms.count >= 100 { break }
        }
        return terms
    }

    static func choices(recognized: [String], vocabulary: [String]) -> [String] {
        var spellings: [String: String] = [:]
        for name in vocabulary {
            let key = VoiceCommand.key(name)
            if spellings[key] == nil { spellings[key] = name }
        }
        var seen = Set<String>()
        var choices: [String] = []
        for transcript in recognized {
            let label = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
            let key = VoiceCommand.key(label)
            guard (1...120).contains(label.count), label.rangeOfCharacter(from: .controlCharacters) == nil,
                  seen.insert(key).inserted else { continue }
            choices.append(spellings[key] ?? label)
            if choices.count >= 4 { break }
        }
        return choices
    }
}
