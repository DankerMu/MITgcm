## Why

#52 要验证守卫自身在配置缺失时会停止。只验证读取工具，无法发现守卫忽略错误后把空文件清单当成检查成功的问题。

## What Changes

- 在隔离仓库中逐项移除一个必要键，直接运行相应脚本，检查退出码、具体键名和是否立即停止。
- 覆盖当前 15 个脚本的 59 处读取，并用每次只放宽一处的反向验证确认测试有效。

## Capabilities

### New Capabilities

- `guard-configuration-errors` 规定配置键缺失时守卫必须报告的结果和自测要求。

### Modified Capabilities

无。

## Impact

仅修改 `scripts/test-guardrails.sh` 与 `scripts/selftest/`。不修改守卫、配置文件、读取工具、集群判定器或 CI。此项独立于 port-readiness。

评审采用 expanded。没有上游建议级别。多种命令入口共用一个临时配置，风险包括配置键和字段、脚本退出码、文件恢复、状态隔离、兼容性与错误诊断。证据见任务清单。
