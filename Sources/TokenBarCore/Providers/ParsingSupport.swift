import Foundation

enum ParsingSupport {
    /// 在解码 JSON 之前做的廉价子串检查。
    static func contains(_ line: Data, _ needle: StaticString) -> Bool {
        line.withUnsafeBytes { hay in
            guard let base = hay.baseAddress else { return false }
            return memmem(base, hay.count, needle.utf8Start, needle.utf8CodeUnitCount) != nil
        }
    }

    static func date(_ text: String) -> Date? {
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) { return date }
        return try? Date.ISO8601FormatStyle().parse(text)
    }
}

extension KeyedDecodingContainer {
    /// 字段缺失或类型不对时返回 nil，而不是让整行失败。
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }

    func count(_ key: Key) -> Int {
        max(0, lenient(Int.self, key) ?? 0)
    }
}
