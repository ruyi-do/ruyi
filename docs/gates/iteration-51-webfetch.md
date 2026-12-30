# 迭代 51 webfetch 验证记录

- 日期：2026-12-30
- 模型：`magpie/opencode-go/deepseek-v4.1-flash`（本机 Magpie 网关 `http://127.0.0.1:3425/v1`）
- 宿主：`/tmp/ruyi-host`（由当前 HEAD 构建），启用 `--enable-webfetch`
- 内核：`.probe-out/ruyi_kernel`（Blood 53 项测试通过）
- 工作区与数据库：临时目录，测试结束后清理

## 场景一：真实公网抓取 + 单次审批

- 会话：real 模式，提示模型调用 `webfetch https://example.com/` 后总结。
- 结果：
  - `GET /sessions/{id}/approvals` 返回 action=`webfetch`、resource=`https://example.com/`、suggestedRule=`https://example.com/*`。
  - 审批 `allow` 返回 outcome=`allowed-once`。
  - 事件计数：`approval/asked` 1、`approval/decided` 1、`effect/intent` 8、`effect/outcome` 8、`tool/call` 1、`tool/result` 1、`turn/end` 1。
  - `tool/result` 文本包含 `fetched https://example.com/ (status 200)` 与示例页正文标题 `Example Domain`。
  - 日志：`discovered 15 magpie models`。

## 场景二：真实 savedRule 同源复用

- 提示模型依次调用两次 `webfetch`：`https://example.com/` 与 `https://example.com/robots.txt`。
- 第一次审批返回 `savedRule={"action":"webfetch","resource":"https://example.com/*"}`。
- 结果：
  - `approval/asked` 总数 1（第二次同源调用未再请求审批）。
  - `webfetch` 工具调用 2 次，NetFetch `effect/intent` 2 次，抓取结果 2 条。
  - `turn/end` 正常到达。

## 未在本记录中证明

- DryRun 设计上把模型调用模拟为直接结束（`finishReason=stop`，不产生 tool call），因此不存在“真实模型在 DryRun 下调用 webfetch”的会话；webfetch 的 DryRun 由宿主 handler 测试覆盖：返回 simulated、零网络、记录 fixture、校验 NetFetch token。
- 24×5 在线 LLM 评测校准见 [iteration-51-live-eval.md](./iteration-51-live-eval.md)。

## 场景三：真实 Magpie 录制 → 完整 Replay 会话

- 使用同一 workspace、同一 sessionId、同一 prompt 与同一 `idempotencyKey`。
- 先跑 Real 会话绘制 12 条 fixtures（含 llm.call、snapshot.create、clock.now、permission.ask、fs.read webfetch）。
- 再起新宿主，导入 fixtures，Replay 模式创建会话，并把 `MAGPIE_BASE_URL` 指向不可达端口 `http://127.0.0.1:1/v1`。
- 结果：Replay 会话 `approval/asked` 0 次，`webfetch` 调用 1 次，NetFetch intent 1 次，`tool/result` 文本与 Real 完全一致，`turn/end` 正常到达；宿主日志只有 Magpie 模型发现被跳过，没有模型或网页请求。
- 过程中修复两处回放确定性问题并加回归测试：
  - `clock.now` fixture key 纳入请求 id，避免同一会话多次取时钟互相覆盖（`TestReplayClockNowDistinguishesRepeatedCalls`）。
  - 显式 `idempotencyKey` 的输入由 `(sessionId, idempotencyKey)` 派生确定性 `inputId`，使模型可见 user message source 与 requestHash 在真实录制和 Replay 中一致（`TestAdmitInputDeterministicIDForIdempotencyKey`）。
- 自动化回归测试：`TestRealBloodKernelWebFetchRecordReplay` 使用真实内核 + 宿主 + 测试 LLM/HTTP 服务完成 Real→Replay 全链路，无需 Magpie 即可在 CI 运行。
