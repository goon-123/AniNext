import Foundation

/// A text people read, written in English in the code. `L("\(count) episodes")` gives
/// it in the app's language; the translations are in Translations/<language>.json, under
/// the English text with %@ for each value (scripts/translations.py turns them into
/// App/<language>.lproj). A text without a translation stays English.
///
/// SwiftUI looks up plain literals itself: `Text("Save")` needs no `L`. Everything that
/// passes through a `String` first does. Never use the result as an identifier, and
/// never store or compare it.
public func L(_ phrase: Phrase) -> String {
    guard let table = Phrases.table, let found = table[phrase.key] else { return phrase.english }
    return phrase.values.isEmpty ? found : Phrases.fill(found, with: phrase.values)
}

/// One or many, as whole texts: `L(count, "1 title", "\(count) titles")`. Endings added
/// to a word ("title" + "s") can't be translated.
public func L(_ count: Int, _ one: @autoclosure () -> Phrase, _ many: @autoclosure () -> Phrase) -> String { L(count == 1 ? one() : many()) }

/// A text known by its English name only at run time, such as an enum's raw value or a
/// genre. Names nobody translated come back as they are.
public func tr(_ english: String) -> String { Phrases.table?[english] ?? english }

/// A word that needs another translation in another place: "Read" is a button and also
/// how a check ended. `name` is what the translations are listed under.
public func tr(_ name: String, or english: String) -> String { Phrases.table?[name] ?? english }

public struct Phrase: ExpressibleByStringInterpolation {
    let key: String
    let values: [String]
    let english: String

    public init(stringLiteral value: String) { key = value; values = []; english = value }
    public init(stringInterpolation parts: StringInterpolation) { key = parts.key; values = parts.values; english = parts.english }

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = "", values: [String] = [], english = ""
        public init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity + interpolationCount * 2)
            english.reserveCapacity(literalCapacity + interpolationCount * 8)
        }
        public mutating func appendLiteral(_ literal: String) { key += literal; english += literal }
        public mutating func appendInterpolation<Value>(_ value: Value) {
            let text = "\(value)"
            key += "%@"; values.append(text); english += text
        }
    }
}

public enum Phrases {
    /// Read once: iOS restarts an app whose language was changed, and so does Settings.
    static let table: [String: String]? = load(Bundle.main)

    static func load(_ bundle: Bundle) -> [String: String]? {
        guard let language = bundle.preferredLocalizations.first, language != "en",
              let file = bundle.url(forResource: "Phrases", withExtension: "strings", subdirectory: nil, localization: language) else { return nil }
        return read(file)
    }
    static func read(_ file: URL) -> [String: String]? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: String]
    }
    /// Puts the values in: %@ in the order they came, %1$@ where the translation needs
    /// another order, %% for a percent sign.
    static func fill(_ text: String, with values: [String]) -> String {
        var result = "", next = 0, rest = Substring(text)
        while let mark = rest.firstIndex(of: "%") {
            result += rest[..<mark]
            rest = rest[rest.index(after: mark)...]
            if rest.first == "%" { result += "%"; rest = rest.dropFirst(); continue }
            if rest.first == "@" {
                if next < values.count { result += values[next] }
                next += 1; rest = rest.dropFirst(); continue
            }
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            if let place = Int(digits), rest.dropFirst(digits.count).hasPrefix("$@") {
                if values.indices.contains(place - 1) { result += values[place - 1] }
                rest = rest.dropFirst(digits.count + 2)
            } else { result += "%" }
        }
        return result + rest
    }
}
