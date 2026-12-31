# Notebook 工具（`.ipynb`）

`notebook` 是面向模型的工具，用于读取和编辑工作区内的 Jupyter Notebook（`.ipynb`），避免模型直接改写整份 JSON。内核在系统提示中引导模型：处理 `.ipynb` 文件时使用 `notebook` 工具而不是原始 JSON 编辑。

工具通过 EHABI 复用现有 `fs.read` / `fs.write` 方法，使用 `op: "notebook"`，EHABI 方法总数保持 20 个不变。读取使用 `FsRead` 能力令牌（`op: "notebook"`、`resource` 为解析后的绝对路径、`write: false`）；编辑使用 `FsWrite` 能力令牌（`write: true`），与普通读写的路径收口和敏感目录拒绝规则一致。

## 工具参数

- `path`（必填）：工作区内的 `.ipynb` 路径，必须以 `.ipynb` 结尾。
- `action`（必填）：`read`、`replace_cell`、`insert_cell`、`delete_cell`。
- `index`：单元格下标，编辑动作必填且为非负整数；`insert_cell` 的合法范围是 `0..cells.len()`，`index == cells.len()` 表示追加到末尾。
- `cellType`：仅 `insert_cell` 必填，取值 `code` 或 `markdown`。
- `content`：`replace_cell` / `insert_cell` 必填，为单元格 `source` 文本。

## 读取（`read`）

`read` 不需要 `index`。宿主解析 nbformat 4 的 `cells` 数组，把每个单元格的 `source`（字符串或字符串数组）规范化为字符串，返回格式化文本：首行为 `notebook: <N> cell(s)`，其后按 `[<index>] <cell_type>` 列出每个单元格源码，代码单元格的 `outputs` 文本摘要以 `  output[<i>]: <text>` 展示。工具结果同时返回 `cells` 数量、原文件 `size` 与 `contentHash`。

读取结果最多约 64 KiB，超出时截断并附加 `[notebook truncated]`，结果带 `truncated: true`。模型读取（请求携带 `callId`）会像普通 `fs.read` 一样记录 `fs/observed` 事件，使随后的 notebook 编辑满足先读后写校验。

## 编辑动作

- `replace_cell`：替换指定单元格的 `source`；若该单元格 `cell_type` 为 `code`，同时清空 `outputs` 为 `[]` 并把 `execution_count` 置为 `null`。
- `insert_cell`：在 `index` 之前插入新单元格，携带 `cell_type`、`source` 与空 `metadata: {}`；代码单元格附带 `outputs: []` 与 `execution_count: null`。
- `delete_cell`：删除指定下标的单元格。

编辑只改动目标单元格的相关字段，其余单元格字段、顶层字段与 `nbformat` 保持不变（未修改单元格的原始 `source` 数组形式也保留）。写回时使用 2 空格缩进的格式化 JSON 并追加换行，通过 `AtomicWrite` 原子落盘，成功后刷新 `fs/observed`，因此连续编辑无需重复读取。

## 先读后写与错误码

编辑已有的 notebook 前必须先通过 `notebook` 的 `read`（带 `callId`）读取；宿主用会话事件中的最新 `fs/observed` 哈希比对当前文件内容，未读过或文件自上次读取后被外部修改均返回 `STALE_READ`，需要重新读取再编辑。

常见错误码：`INVALID_ARGS`（路径非 `.ipynb`、动作或下标非法、缺少 `content`/`cellType`、超过内容上限或单元格上限、Notebook JSON 无效）、`STALE_READ`、`PATH_DENIED`（路径越出工作区或位于 `.git` 等敏感目录）、`NOT_FOUND`、`CAPABILITY_DENIED`（令牌的 `op`、资源路径或读写标记不匹配）、`IO_ERROR`。工具层校验失败返回 `INVALID_ARGS` 工具错误，宿主失败码原样作为工具错误呈现。

## 限制

- 单个单元格 `content` 上限 200 KiB（204800 字节），内核与宿主都会校验。
- 单个 notebook 最多 1000 个单元格：解析时超过上限返回 `INVALID_ARGS`，达到上限后 `insert_cell` 也返回 `INVALID_ARGS`。
- Notebook 文件读取沿用 `fs.read` 的 2 MiB 单文件上限；模型可见的格式化内容截断到约 64 KiB。
- 仅支持 nbformat 4 结构（含 `cells` 数组）；格式版本不符或 JSON 无法解析返回 `INVALID_ARGS`。

## 示例

读取：

```json
{"path": "analysis/demo.ipynb", "action": "read"}
```

替换第 1 个单元格为代码并清空其旧输出：

```json
{"path": "analysis/demo.ipynb", "action": "replace_cell", "index": 1, "content": "print('updated')\n"}
```

在第 0 个单元格前插入 Markdown 说明：

```json
{"path": "analysis/demo.ipynb", "action": "insert_cell", "index": 0, "cellType": "markdown", "content": "## Notes"}
```

## DryRun 与 Replay

`notebook` 读写沿用 `fs.read` / `fs.write` 的 fixture 约定：DryRun 下不落盘并返回 `simulated: true`，同时记录结果；Replay 下按相同请求参数回放已记录结果，不修改文件。
