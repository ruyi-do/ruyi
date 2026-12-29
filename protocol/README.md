# protocol — 语言无关共享契约（JSON golden vectors）

按 [ADR 0006](../docs/adr/0006-retire-typescript-contract-layer.md) 与 [ADR 0007](../docs/adr/0007-single-writer-identities.md)，原 TypeScript 契约实现、Node 测试与跨语言 canonical JSON 黄金向量均已退役；本目录只保留**语言无关的 JSON 契约**（事件目录、效应/权限向量、EHABI schema、DeepSeek profile），由 Go 契约测试（`tests/go`）、Blood 内核测试与桌面端 DTO 共同消费。`policyDigest` 与 `requestHash` 采用单写者身份，不再依赖 JSON canonicalization。

| 路径 | 内容 |
| :--- | :--- |
| [`events/catalog.json`](./events/catalog.json) | 事件目录（37 种事件）与 surface 事件子集 |
| [`rules/effects.json`](./rules/effects.json) | 闭合 Effect 词汇表（7 capability + 5 meta） |
| [`rules/precedence-vectors.json`](./rules/precedence-vectors.json) | 权限优先级黄金向量（内核与宿主共享） |
| [`ehabi/methods.json`](./ehabi/methods.json) | EHABI v1 方法/通知 schema |
| [`deepseek/profile.json`](./deepseek/profile.json) | DeepSeek API 版本钉住 profile（`1-verified`） |

验证入口：`cd tests/go && go test -count=1 .`（契约向量、不变量、架构与设计原则守护）。
