# TokenBar Verified 1.1.1 参考费用说明

2026-12-29 核对。显示美元，采用公开文本 API 标准档。实际套餐、账户额度、税费、工具调用、音视频、缓存存储和第三方平台加价不在估算范围。没有服务层级字段的请求采用标准档。价格在本地计算，不上传日志，不会自动拉取价格。

## 汇总规则

每次请求分别计算未缓存输入、缓存读取、短期写入、长期写入、输出五项。推理已含在输出中，缓存写入以完整写入价计算一次。先累加各请求未舍入的金额，再显示美分。用量大字保留原先口径，不含缓存读取，费用包含它。费率按当前快照折算历史请求，已记录切换日期的例外按请求时间处理，日期边界统一使用 UTC。历史单价未全部重建。

- [OpenAI 标准价](https://developers.openai.com/api/docs/pricing.md)按单次总输入含缓存判断。仅有长档的型号在超过 272,000 时整次换档。模型页面另见 [GPT-5](https://developers.openai.com/api/docs/models/gpt-5)、[GPT-5 Codex](https://developers.openai.com/api/docs/models/gpt-5-codex)、[5.1 Codex](https://developers.openai.com/api/docs/models/gpt-5.1-codex)、[5.2 Codex](https://developers.openai.com/api/docs/models/gpt-5.2-codex)和 [5.3 Codex](https://developers.openai.com/api/docs/models/gpt-5.3-codex)。[提示缓存](https://developers.openai.com/api/docs/guides/prompt-caching)的 30 分钟和 12 小时写入档分别为 1.25 倍及 2.5 倍。Codex 日志只给写入总量时使用默认 30 分钟档，无法推断混合有效期。
- [OpenAI 账号说明](https://help.openai.com/en/articles/11369540-using-codex-with-your-chatgpt-plan)明确 ChatGPT 登录的自动审查不收费。面板按此口径处理带 Guardian 标记的响应及 codex-auto-review。后者没有独立的公开 API 费率。普通模型同名请求不受影响。带公开型号的自动审查折算值在悬停说明及 --audit 中单列，不能据此判断实际登录状态或账单。
- [Anthropic 价目表](https://platform.claude.com/docs/en/about-claude/pricing)分别列出 5 分钟、1 小时的写入价和各型号的读取价。Haiku 5.5 总输入超过 100,000 时按长档。支持的型号按明示的 fast 和 us 区域参数叠加倍率。未识别的云平台或批量折扣不推算。
- [Gemini 标准价](https://aistudio.google.com/docs/pricing)中 3.1 Pro Preview 的长档门槛为 200,000。3.8 和 3.6 Flash 在 2027-01-01 调价。[Gemini 4 缓存规则](https://aistudio.google.com/docs/caching#gemini-4-caching-pricing-changes)从 2027-01-12 对日志明确报告的写入按 1.25 倍计。未提供写入明细时不估算新增写入量。
- [Google 公布的 Argon 价格](https://blog.google/innovation-and-ai/models-and-research/gemini-models/introducing-gemini-4-argon/)仅适用于公开版。gemini-4-argon-trial 的本机显示名为 Gemini 4 Argon，未找到试用版独立单价。因此参考总计包含单独标注的公开版折算，2026-11-30 及之前按发布优惠，之后按常规价。悬停可以查看剔除此项后的金额，试用版没有被标记成独立官方报价。
- 未知单价及缺日期且足以影响选价的请求仅计用量，提示缺价。金额旁的星号表示存在未定价请求。

## 核验

运行 bash build.sh，构建及回归在独立新目录完成。已安装程序支持只读核验，示例见下方。

```bash
"/Applications/TokenBar Verified.app/Contents/MacOS/TokenBar" --audit 2026-12-29T10:16:30+08:00
```

输出中的 usd 为含试用版折算的总额，proxy 是其中的试用版折算，reviewList 为可按公开型号折算但已排除的审查额，unknown 为无法确定费率的请求数。各项使用 8 位小数便于对账。
