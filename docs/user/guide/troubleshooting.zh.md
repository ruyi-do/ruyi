# 常见排障

## 桌面端提示找不到宿主或内核

桌面端按 `RUYI_HOST_BIN` / `RUYI_KERNEL_BIN` → `.app/Contents/Resources/bin/` → 仓库 `.probe-out/` / `bin/` → `PATH` 的顺序查找二进制。

- 若使用 Release DMG，确认 `Ruyi.app/Contents/Resources/bin/` 内同时包含 `ruyi-host` 与 `ruyi_kernel`。
- 若从源码开发运行，先执行 `make kernel-build` 并构建 `ruyi-host` 到 `.probe-out/`，或显式设置 `RUYI_HOST_BIN` / `RUYI_KERNEL_BIN`。

## 首次打开 DMG 提示「无法验证开发者」或「已损坏」

当前 Release 构建使用 ad-hoc 签名、尚未经过 Apple 公证。运行以下命令移除隔离属性后重新打开（或在「系统设置 → 隐私与安全性」中点击「仍要打开」）：

```sh
xattr -cr /Applications/Ruyi.app
```

## 模型调用返回 401 或提示未配置

- 在桌面端 **Provider Keys** 对话框重新保存对应提供商的 API Key，保存后会自动触发 `POST /providers/reload` 热加载。
- 若使用环境变量或自定义路径，检查 `auth.json` 是否位于 `~/.ruyi/auth.json`（或 `RUYI_AUTH_FILE` 指定的路径）且权限为 `0600`。

## 审批一直不弹

- 确认当前会话处于 `real` 模式。
- 确认审批策略为 `ask`（`never` 会直接拒绝需审批动作，不会弹窗）。
- 确认当前模式不是 `plan`（`plan` 模式会直接拒绝写类工具与 `shell.exec`）。

## Revert 没有立即生效

Revert 采用两段式流程：需要先 **Stage**，再 **Commit**。提交新的 prompt 也会自动 commit 已暂存的 revert。详情见[Diff 与 Revert](../features/diff-revert.zh.md)。

## 宿主或内核异常退出

重新打开桌面端或调用 `POST /sessions/{id}/resume` 会执行幂等恢复：闭合中断的 turn、对账未结算 Effect，不会自动重派副作用。

## 本地验证与 CI 命令

```sh
make test                 # Go 契约、不变量、架构守护与 host-go 测试
make eval                 # 24 项本地评测
make goals                # 目标度量检查
make kernel-test          # Blood 内核测试
make kernel-integration   # Blood 内核集成测试
make desktop-test         # Flutter analyze 与测试
```

原始 Go 入口：`cd tests/go && go test -count=1 ./...`、`cd host-go && go test -race ./... && go vet ./...`。
