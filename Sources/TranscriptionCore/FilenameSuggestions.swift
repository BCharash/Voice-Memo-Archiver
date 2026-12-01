import Foundation
import NaturalLanguage

public enum LabScope: String, CaseIterable, Identifiable, Sendable {
    case opening = "First 30 seconds", full = "Full recording"
    public var id: String { rawValue }
    public func sampleCount(available: Int, rate: Double) -> Int {
        self == .opening ? min(available, Int(30 * rate)) : available
    }
}

public enum SuggestionMethod: String, CaseIterable, Identifiable, Sendable {
    case sentences = "First meaningful sentence", twoSentences = "First two meaningful sentences", thirtySeconds = "Opening 30 seconds", full = "Full transcript"
    public var id: String { rawValue }
}
public struct FilenameSuggestion: Identifiable, Sendable {
    public let method: SuggestionMethod
    public let filename: String?
    public let evidence: String
    public var id: SuggestionMethod { method }
}

/// Extractive lab baseline: select wording from the transcript, not an invented
/// summary. No additional generative model, network call or recording mutation.
public enum FilenameSuggestions {
    private static let stop = Set("a an the and or but of to in on at for from with by as is was were be been being am are i me my we our you your it its this that these those there here then so just really very had have has do did does would could should can will about into out up down um uh okay ok hello hi thank thanks recording record dream interview interviewing journal diary today morning afternoon evening night monday tuesday wednesday thursday friday saturday sunday january february march april may june july august september october november december first second third fourth fifth sixth seventh eighth ninth tenth eleventh twelfth thirteenth fourteenth fifteenth sixteenth seventeenth eighteenth nineteenth twentieth thirtieth one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty hundred thousand o a os as de da do das dos e um uma eu meu minha nós voce você com para por em no na que era foi sonho entrevista hoje dia manhã tarde noite segunda terça quarta quinta sexta sábado domingo janeiro fevereiro março abril maio junho julho agosto setembro outubro novembro dezembro".split(separator: " ").map(String.init))
    private static let categories: [(String, String)] = [
        ("dream|dreaming|sonho", "Dream"), ("interview|interviewing|entrevista", "Interview"),
        ("field notes?|field recording", "Field Notes"), ("oral history", "Oral History"),
        ("press conference", "Press Conference"), ("news briefing|briefing", "Briefing"),
        ("dispatch", "Dispatch"), ("report|reporting|reportage", "Report"),
        ("subject", "Subject"), ("meeting", "Meeting"), ("conversation", "Conversation"), ("reflection", "Reflection"), ("commentary", "Commentary"), ("journal|diary", "Journal")
    ]
    public static func firstMeaningfulSentence(_ text: String) -> String {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var first = ""
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if contentWords(sentence).count >= 2 { first = sentence; return false }
            return true
        }
        return first
    }
    public static func make(text: String, originalTitle: String, scope: LabScope) -> [FilenameSuggestion] {
        let category = category(in: text) ?? category(in: originalTitle)
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var sentences: [(text: String, words: [String])] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            let words = contentWords(sentence)
            if words.count >= 2 { sentences.append((sentence, words)) }
            return true
        }
        let methods: [SuggestionMethod] = scope == .opening ? [.sentences, .thirtySeconds] : [.full]
        return methods.map { method in
            guard !sentences.isEmpty else { return FilenameSuggestion(method: method, filename: nil, evidence: "Not enough meaningful speech. Keep or edit the current filename.") }
            let chosen: [(text: String, words: [String])]
            if method == .sentences {
                chosen = Array(sentences.prefix(2))
            } else {
                // Repeated content words select a representative sentence. Length
                // normalization prevents long sentences winning by word count.
                var frequency: [String: Int] = [:]
                for sentence in sentences { for word in Set(sentence.words.map { $0.lowercased() }) { frequency[word, default: 0] += 1 } }
                let index = sentences.indices.max { lhs, rhs in
                    func score(_ index: Int) -> Double {
                        let words = Set(sentences[index].words.map { $0.lowercased() })
                        return words.reduce(0) { $0 + Double(frequency[$1, default: 0]) } / sqrt(Double(words.count))
                    }
                    let a = score(lhs), b = score(rhs)
                    return a == b ? lhs > rhs : a < b
                }!
                chosen = [sentences[index]]
            }
            var words = chosen.flatMap(\.words)
            if let category {
                let reserved = Set(contentWords(category).map { $0.lowercased() })
                words.removeAll { reserved.contains($0.lowercased()) }
            }
            var seen = Set<String>()
            words = words.filter { seen.insert($0.lowercased()).inserted }
            let phrase = Array(words.prefix(8)).joined(separator: " ")
            guard !phrase.isEmpty else { return FilenameSuggestion(method: method, filename: nil, evidence: "Not enough meaningful speech for a title.") }
            let stem = [category, phrase.prefix(1).uppercased() + phrase.dropFirst()].compactMap { $0 }.joined(separator: " — ")
            return FilenameSuggestion(method: method, filename: String(stem.prefix(90)).trimmingCharacters(in: .whitespaces) + ".m4a", evidence: chosen.map(\.text).joined(separator: " "))
        }
    }
    public static func category(in text: String) -> String? {
        // Only an introductory declaration supplies a category, not an incidental
        // mention later in a story. Current source title is a secondary hint.
        let opening = String(text.prefix(160)).lowercased().replacingOccurrences(of: "^[0-9\\s_./-]+", with: "", options: .regularExpression)
        for (pattern, label) in categories {
            if opening.range(of: "^\\s*(?:(?:this is|this was|i am|i'm|i was|i had|today|a|an|my|another|new)\\s+){0,3}(?:" + pattern + ")\\b", options: .regularExpression) != nil { return label }
        }
        return nil
    }
    private static func contentWords(_ text: String) -> [String] {
        // Numeric dates, ordinal numbers, month/weekday words and intro filler
        // never get inserted into generated names. No date is inferred or added.
        let expression = try! NSRegularExpression(pattern: "[\\p{L}]+(?:['’][\\p{L}]+)?")
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.matches(in: text, range: range).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            let word = String(text[range]), lower = word.lowercased()
            guard word.count > 1, !stop.contains(lower), !["st", "nd", "rd", "th", "s", "m"].contains(lower) else { return nil }
            return word
        }
    }
}
