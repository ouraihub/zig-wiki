# 目录与元数据

`zig-wiki init --dry-run` 可预览补全结果。重新执行 `init` 时，已有索引链接的默认概览、缺少的日志与维护指引可以补建；索引丢失时根据现有活动页重建。工具先校验拟生成的目录，不改已有页面。遇到自定义断链、无效元数据或冲突，先运行 `zig-wiki check` 修复。

从 [minimal-wiki](../examples/minimal-wiki/) 复制结构。在工具仓库根运行 `zig-wiki check --root examples/minimal-wiki`，预期退出 0。

- [wiki/index.md](../examples/minimal-wiki/wiki/index.md) 用普通 Markdown 链接登记每个 `active` 页面一次；另一个活动页的链接不能替代索引。归档页如果列入索引，该行以 `(historical)` 结尾。
- [wiki/log.md](../examples/minimal-wiki/wiki/log.md) 按时间追加。二级标题写 `## [YYYY-MM-DD] update | greeting.output`，动作与 ID 只用 ASCII 字母、数字、点、短横线、下划线。
- `wiki/active/` 放现行契约与草稿。`archive/` 放旧版。`sources/`、`summaries/`、`schema/` 是可选约定，并非必须创建的目录。所有子目录中的 Markdown 都会被扫描；外部原文可保留在 Wiki 外，避免将不兼容的头部当成元数据。

## [活动页实例](../examples/minimal-wiki/wiki/active/greeting.md)

UTF-8，首行和元数据末行各为 `---`。支持简单标量、行内列表或等缩进的 `- ` 列表，不是完整 YAML。不接受未知键或重复键，空列表写 `[]`。

| 字段 | 含义 |
|---|---|
| `id` | 全局唯一，字符同日志 ID；文件改名时保持稳定 |
| `kind`、`owner` | 非空的页面类别和责任人或团队 |
| `status` | `active` 是当前契约；`draft` 不能覆盖 Git 差异 |
| `updated` | 最后核对日期，真实日历日期 `YYYY-MM-DD` |
| `code_refs` | 项目根相对路径。引用目录时写成 `- src/ # 入口模块`，用途注释必填 |
| `contract_refs` | 项目根相对的关联文件，例如 `docs/api.md`；不是 ID |
| `supersedes` | 被替代的归档 ID；没有时也要写 `[]` |
| `verified_by` | 可选，实际验证对应的 Git 提交哈希列表；推荐完整 SHA，命令和结果写正文 |

普通正文链接相对页面本身；允许项目内的 `../`，不用绝对路径、越界路径或符号链接。只检查本地目标存在性，不检查章节锚点和外部站点。

## 替换契约

普通原文快照可以没有元数据。需要可追踪替换时，旧页面移到 `archive/`，保留独立 `id`，设 `status: archived` 或 `deprecated`，填写 `replaced_by: [greeting.output]`；新页的 `supersedes` 列出旧 ID。两个活动页不能互相替代。归档后重定位链接，再检查索引。
