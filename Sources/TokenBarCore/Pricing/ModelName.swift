import Foundation

public enum ModelName {
    /// 去掉平台前缀、日期后缀和上下文标记，得到用于计价和分组的型号 id。
    public static func normalize(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if name.hasPrefix("openai/") { name = String(name.dropFirst(7)) }
        if name.hasPrefix("google/") { name = String(name.dropFirst(7)) }
        if let range = name.range(of: "claude-") { name = String(name[range.lowerBound...]) }
        if name.hasPrefix("models/") { name.removeFirst("models/".count) }
        for pattern in [#"\[[^\]]*\]$"#, #"-v\d+:\d+$"#, #"[-@](\d{8}|\d{4}-\d{2}-\d{2})$"#] {
            name = name.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        // Antigravity 把思考档位拼在型号后面，单价与档位无关。
        if name.hasPrefix("gemini-") || name.hasPrefix("claude-") {
            name = name.replacingOccurrences(of: #"(-(extra-low|xhigh|thinking|high|medium|low|max))+$"#,
                                             with: "", options: .regularExpression)
        }
        return aliases[name] ?? name
    }

    /// 产品里的叫法 → 定价页的型号（对应关系按名称推断）。
    private static let aliases = [
        "gemini-argon": "gemini-4-argon", "gemini-neon": "gemini-4-neon", "gemini-carbon": "gemini-4-carbon", "gemini-hydrogen": "gemini-4-hydrogen",
        "gemini-3.1-pro": "gemini-3.1-pro-preview", "gemini-3-flash": "gemini-3-flash-preview",
    ]

    /// "Claude Opus 5.5 (Thinking)" → "claude-opus-5-5"。
    public static func fromLabel(_ label: String) -> String {
        var name = label.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "-")
        if name.hasPrefix("claude-") { name = name.replacingOccurrences(of: ".", with: "-") }
        return normalize(name)
    }

    /// 面向界面的名称，例如 "Opus 5.6"、"GPT-6.1 Sol"。认不出的型号原样返回。
    public static func display(_ raw: String) -> String {
        let parts = normalize(raw).split(separator: "-").map(String.init)
        guard parts.count >= 2 else { return raw == "unknown" ? "未知模型" : raw }
        if parts[0] == "claude" {
            let words = parts.dropFirst().filter { Int($0) == nil }
            let numbers = parts.dropFirst().filter { Int($0) != nil }
            guard let family = words.first else { return raw }
            return ([family.capitalized, numbers.joined(separator: ".")] + words.dropFirst().map(\.capitalized))
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
        if parts[0] == "gemini" {
            return (["Gemini"] + parts.dropFirst().map(\.capitalized)).joined(separator: " ")
        }
        if parts[0] == "gpt" {
            return (["GPT-" + parts[1]] + parts.dropFirst(2).map(\.capitalized)).joined(separator: " ")
        }
        return raw
    }
}
