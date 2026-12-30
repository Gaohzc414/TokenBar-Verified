# TokenBar Verified 1.2.1

在 Mac 菜单栏查看 **Codex、Claude Code 和 Antigravity** 的今日 Token 用量。点击图标可按工具或模型查看明细、近 7 天趋势和美元参考费用。用量统计离线读取本机日志。Antigravity 额度可通过已登录的官方 CLI 联网查询，无需额外的 API 密钥。

**运行环境**　Apple Silicon Mac，macOS 14 或更高版本。

**相关文档**　[版本记录](CHANGELOG.md) · [参考费用与计价规则](PRICING.md)

## 构建与安装

准备好包含 Swift 6.1 和 macOS SDK 的 Xcode 命令行工具。在仓库根目录运行以下命令。

```bash
bash build.sh
```

脚本使用仓库内的 zstd 1.6.0 源码，离线构建 arm64 应用，完成本地签名并运行[回归测试](Tests/Regression.swift)。构建通过后，终端最后两行会分别给出新建的构建目录中的应用副本和临时目录中的签名包。

1. 在访达中打开第二个路径所在的目录，将 `TokenBar Verified.app` 拷贝到“应用程序”。如果已有同名应用，先退出并另存旧版。
2. 打开应用，在屏幕顶部寻找柱状图图标。它不占用 Dock，首次扫描时会短暂显示省略号。
3. 在面板底部选择自动刷新间隔，或点击“刷新”。默认每分钟刷新一次。需要登录时自动运行，可在应用安装到固定路径后勾选“开机自启”。

构建脚本不会自动安装或启动应用。每次构建使用新目录并保留中间文件和测试产物。同步目录有时会给应用附加 Finder 元数据，检查签名时可使用第二个路径下的原始签名包。

## Antigravity 自动查询

在「订阅额度」顶部开启「Antigravity 联网查询」。需要支持 [`agy usage --json`](https://antigravity.google/docs/cli/commands/usage/) 的 Antigravity CLI 和支持额度查询的登录账号。应用依次查找 `~/.local/bin/agy`、`/opt/homebrew/bin/agy` 和 `/usr/local/bin/agy`。仅用 Gemini API 密钥登录时，此命令不可用。

- 首次使用时，若检测到 Antigravity 的 `statusLine` 已接入 TokenBar Verified，默认开启。其他用户默认关闭。手动选择后沿用该设置。
- 开启时，应用启动后查询一次，运行期间每 5 分钟查询。打开额度页、重新展开该页或电脑唤醒时，若距上次查询不足 60 秒则复用已有结果。额度页的「刷新」可立即查询，同时只运行一个请求。底部的刷新间隔仅控制本地扫描。
- 查询在后台运行，无需打开终端或发送模型提示。CLI 自行处理登录和网络请求，可能生成自己的运行日志。TokenBar 不读取登录令牌，不保存命令原文或错误输出。失败或超过 25 秒未返回时沿用本地记录，卡片右上角为最近一次成功获取的时间。
- 关闭联网查询后仍可接收状态栏上报。模拟数据模式、`--quota`、`--audit` 和 `--capture-quota` 不会启动 CLI。

## 订阅额度

切换到「订阅额度」，查看服务返回的套餐、剩余和已用百分比、重置时间。菜单栏仍显示今日用量，自动刷新开启时悬停可预览额度。百分比按服务实际返回的账号或额度组展示，不按模型用量推算。不同工具中的同名模型可能属于完全不同的套餐。

- **Codex** 自动从本机 `token_count.rate_limits` 读取最近快照，包括不带用量明细的事件。按实际窗口时长显示，例如 5 小时和 7 天。多个账号在同一目录使用时，显示最近上报的额度组，不保证对应当前登录账号。
- **Claude Code** 和 **Antigravity CLI** 支持各自的官方状态栏接口。展开「如何接入」，将显示的配置合并到对应的 CLI 设置中。已有自定义状态栏时不要替换它，可在原脚本中将同一份标准输入另传给下方命令。应用不会自动改写第三方设置。Antigravity 支持 `stack_with_default` 保留默认栏。
- 状态栏仅收到额度时才记录。未开启主动查询时，使用相应的 CLI 后等待其上报。Claude 可能没有套餐名。Antigravity 按额度组显示，只有绝对余额时不推算百分比。桌面端单独使用不一定会触发 CLI 更新。
- 观察时间是本机收到的时间。超过 15 分钟标为旧快照，到达重置时间后停止显示旧百分比，不假设已经恢复到 100%。超过 8 天的快照不展示。Codex 和 Claude Code 刷新只读取本机数据。
- CLI 适配器只保存额度、套餐标签、时间与额度组名，路径为 `~/Library/Application Support/TokenBar Verified/Quota/`。相同快照在五分钟内合并。不会保存 CLI 传入的邮箱、会话标识或目录。Codex 快照随原有增量缓存保存。

以下命令中，第一条只读核验额度，后两条由 CLI 通过标准输入传递 JSON，通常无需手动执行。

```bash
"/Applications/TokenBar Verified.app/Contents/MacOS/TokenBar" --quota
"/Applications/TokenBar Verified.app/Contents/MacOS/TokenBar" --capture-quota claude-code
"/Applications/TokenBar Verified.app/Contents/MacOS/TokenBar" --capture-quota antigravity
```

接口说明见 [Codex 共享用量](https://help.openai.com/en/articles/20001516-managing-usage-with-gpt-6-astra-in-chatgpt-and-codex)、[Claude Code 状态栏](https://code.claude.com/docs/en/statusline) 和 [Antigravity 状态栏](https://antigravity.google/docs/cli/statusline/)。

## 如何读懂用量

**菜单栏总量 = 非缓存输入 + 缓存创建 + 输出**。输出包含推理 Token。缓存读取在面板的 `Cache Read` 中单列，计算参考费用时按相应费率计入。

菜单栏始终显示今日用量。面板可以切换今日、近 7 天、近 30 天或全部历史。近 7 天指今天和前 6 个本地自然日。图表始终展示最近 7 天。

**参考费用**按内置的公开文本 API 价格逐次估算，显示到美分。点击费用卡片可显示或隐藏金额。1.1.1 按 ChatGPT 登录口径只统计 Codex 自动审查的用量，另行标注 Argon Trial 按公开版折算的金额。缺少可靠费率的请求保留用量并提示缺价。价格不会联网自动更新，估算值与实际订阅账单可能不同。详见[计价依据与例外](PRICING.md)。

## 数据来源

| 工具 | 默认读取位置 | 统计方式 |
| --- | --- | --- |
| Codex | `~/.codex/sessions/` 和 `~/.codex/archived_sessions/` | 读取 JSONL 及其 zstd 压缩文件，按响应 ID 合并明细，匹配旧格式快照并排除继承的用量。 |
| Claude Code | `~/.claude/projects/` 和 `~/.config/claude/projects/` | 按消息 ID 和请求 ID 合并流式记录，优先保留更完整的输出。 |
| Antigravity | `~/.gemini/` 下的 `antigravity`、`antigravity-cli`、`antigravity-ide` 各自的 `conversations/` | 按响应 ID 关联 SQLite 中的 `steps` 和 `gen_metadata`。缺少时间的记录仅计入全部历史。 |

应用进程可用 `CODEX_HOME` 或 `CLAUDE_CONFIG_DIR` 指定对应的配置根目录。从访达或登录项启动时，终端里设置的环境变量可能没有生效。

如果某项今日用量为零，请先检查对应目录是否存在、日志是否仍在更新。上游格式变化可能影响解析。只提供上下文总数的估算和无法核实的累计差额不会作为新请求补入。

## 只读核验

安装到“应用程序”后，可在终端查看与面板使用相同统计逻辑的摘要。第二条命令用指定的截止时间重算各周期，适合对账。

```bash
"/Applications/TokenBar Verified.app/Contents/MacOS/TokenBar" --audit
"/Applications/TokenBar Verified.app/Contents/MacOS/TokenBar" --audit 2026-12-29T10:16:30+08:00
```

- `repeat=true` 表示同一截止时间连续刷新两次得到相同摘要。它不能证明所有源日志都存在。
- `failed` 和 `skipped` 分别表示读取失败的文件数和跳过的记录数。`undated`、`contextOnly` 和 `gaps` 提示缺少时间、仅有上下文总数和累计值断档。
- `usd` 是参考总额，`proxy` 是其中的试用版折算金额，`reviewList` 是已排除的可识别自动审查折算金额，`unknown` 是无法确定费率的请求数。

`--audit` 不写入应用缓存或偏好设置。要用模拟数据核验，可将 `TOKENBAR_DATA_HOME` 指向自备目录，在其中按需建立 `codex/sessions/`、`codex/archived_sessions/`、`claude/projects/` 或 `antigravity/conversations/`。构建脚本的回归测试会自行生成模拟数据。

[Checks/compare.py](Checks/compare.py) 是迁移时使用的辅助脚本，需要 Python 3.14、旧版缓存及对应日志。它未覆盖所有后续日志格式，遇到活动的 SQLite WAL 时会停止。日常核验建议使用 `--audit`。

## 本地缓存与隐私

- 缓存目录为 `~/Library/Application Support/TokenBar Verified/Batches/`。应用在有变化时追加批次，运行期间两次保存至少间隔 5 分钟。面板可以先于磁盘缓存更新。
- 未找到可用的新缓存时，应用尝试只读导入旧版的 `~/Library/Application Support/TokenBar/cache.json`。即使源日志不再存在，已缓存的历史用量仍会保留。
- 缓存含文件路径、模型名、时间、会话及响应标识和用量，不含对话正文。请勿将日志或缓存提交到仓库。长期使用会增加磁盘占用。
- 开机自启使用 `~/Library/LaunchAgents/local.tokenbar.verified.plist`。关闭时会将此文件改名留存，变更在下次登录时生效。

## 许可证

TokenBar Verified 的项目代码采用 [MIT 许可证](LICENSE)。公开版本从 1.1.1 开始。

仓库包含 zstd 的解压源码，遵循[随附的 BSD 许可证](Vendor/zstd/LICENSE)。
