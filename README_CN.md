[English](README.md)

# zig-wiki：检查文档和代码的对应关系

[MIT 许可证](LICENSE)

**终端命令｜在有 `wiki/` 的项目根目录检查文档：**

```powershell
zig-wiki check
```

`Blocking: false` 表示没有阻塞项。查看完整健康报告用 `zig-wiki report`。检查命令不改正文、不调用模型，也不执行提交里写的命令。

项目没有 Wiki？在项目根执行 **`zig-wiki init`**，补充模板中的项目行为并提交。以后直接用 `zig-wiki impact` 查看最近一次提交，用 `zig-wiki impact --working-tree` 查看未提交变化。无需 `zig-wiki.json`，不用改 `build.zig`。找不到命令时先[安装](docs/01-快速开始.md)。

命令失败时，终端显示本机日志路径。执行 `zig-wiki logs --last` 查看最近一次失败，`zig-wiki logs --open` 打开文件夹。[日志管理与隐私](docs/05-命令行与故障排查.md#本机异常日志)

## 项目维护者参考

1. [快速开始](docs/01-快速开始.md)：从源码构建，检查一个三页 Wiki。
2. [已有项目接入](docs/02-已有项目接入指南.md)：三个文件写什么、怎样接入编码助手、提交后如何复核。
3. [目录和元数据](docs/03-Wiki目录与元数据规范.md)：索引、路径、归档关系。
4. [LLM 协作](docs/04-LLM协作与维护指南.md)：维护指令、证据和人工审核。
5. [命令与排障](docs/05-命令行与故障排查.md)：退出码、报告、发布计划。

[最小项目](examples/minimal-wiki/)只需要本仓文件。检查当前文档用 `check`；提交后定位需要复核的页面用 `impact`；要保留健康报告用 `report`。
