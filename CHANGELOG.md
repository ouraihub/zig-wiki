# Changelog

## [v0.2.0](https://github.com/ouraihub/zig-wiki/releases/tag/v0.2.0) (2026-12-15)

- 命令失败和报告遇到阻塞项时自动写入本机诊断日志。用 `zig-wiki logs --last` 查看最近一份记录，报告的标准输出保持原格式。
- 日志不保存原始参数、页面正文或子进程输出。工作目录不可读时仍记录失败，读取历史时跳过已清理的条目。

[比较 v0.1.0 与 v0.2.0](https://github.com/ouraihub/zig-wiki/compare/v0.1.0...v0.2.0)

## [v0.1.0](https://github.com/ouraihub/zig-wiki/releases/tag/v0.1.0) (2026-12-14)

- 在项目根运行 `zig-wiki init` 创建知识库，重复执行不会覆盖已有页面。
- 使用 `check` 检查元数据和链接，`impact` 定位变更影响，`report` 输出 Markdown 或 JSON。
- 支持审核发布计划和复核证据。提交声明不作为验证结果，证据不能覆盖阻塞项。
- 提供独立 CLI 和 Zig 构建步骤，详见[接入指南](docs/02-已有项目接入指南.md)。
