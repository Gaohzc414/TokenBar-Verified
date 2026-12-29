/// 已启用的 Provider。新增工具：实现 LineLogProvider 或 DatabaseProvider，加到这里，并在 DataRoots 里给出目录。
public enum Providers {
    public static let all: [any UsageProvider] = [ClaudeCodeProvider(), CodexProvider(), AntigravityProvider()]
}
