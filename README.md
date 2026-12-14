# zig-wiki

[MIT License](LICENSE)

Failed commands print a local log path on stderr. Run `zig-wiki logs` to list logs, `logs --last` to read the latest, `logs --open` to open their folder, or `logs --clean` to clear this tool's logs across projects. Logs include the working directory; review before sharing.

[在自己的项目里建哪三个文件？](docs/02-已有项目接入指南.md) · [中文指南](README_CN.md) · [Minimal project](examples/minimal-wiki/)

Run **`zig-wiki init`** once, then **`zig-wiki check`** from the project containing `wiki/`. `zig-wiki impact` checks the latest commit; `--working-tree` includes pending files instead. `zig-wiki report --planned` reads `.zig-release/plan.json`. See `zig-wiki --help` and `zig-wiki --version`.

To install from source, run `zig build` here and add `zig-out/bin` to `PATH`. Try `zig-wiki check --root examples/minimal-wiki --format json` from this checkout. Expect three files and no blocking findings. An empty `verified_by` is intentional in the example.

Standalone Zig 0.17.1 checks for Markdown wiki repositories. It has no dependency on zigui or other repositories.

```sh
zig build test
zig build run -- check --root /path/to/project
zig build run -- check --root /path/to/project/wiki --format json
zig build run -- impact --root /path/to/project --diff HEAD~1..HEAD
zig build run -- report --root /path/to/project --format json
zig build run -- report --root /path/to/project --release-plan /path/to/project/.zig-release/plan.json
```

From a project root, `check` and `report` select `wiki/` by default. `--root` also accepts the `wiki/` directory itself or a standalone wiki with `index.md` or `active/`. The tool scans Markdown under the wiki directory. It resolves inline Markdown links from each page and `code_refs` and `contract_refs` from the project root. Local links can include `..` within the project, percent escapes, and fragments. Absolute paths, paths outside the project, and symlink targets are rejected.

`check` validates local references, page metadata, index entries, archive relationships, and `log.md` entry headings (`## [YYYY-MM-DD] <operation> | <id>`). `impact --diff` compares the two Git commits and reports affected pages. A current page that supersedes another current page is flagged for human review. Review contradictions in prose by reading the referenced contracts.

`report --release-plan` checks a schema 1 plan against the selected repository. It uses the plan's full commit hashes to recompute the Git range and checks its non-merge commits, changed paths, and trailers. For a first release (`base_ref: null`), it uses the full tree and history at `code_head`. Later commits do not extend the range. `--release-plan` and `--diff` are mutually exclusive.

The repository field must match the Git project directory name. The subject, scope, type and required body are checked against Git, including per-commit active documentation for `Docs-Impact: update`. The changelog preview is display only. Missing or mismatched plan evidence and incomplete or unknown trailers are blocking `unverified` findings. `Verification` trailers describe claimed checks. Wiki never runs those commands and reports matching claims as advisory `unverified` findings.

Markdown is the default output. `--output` requires a new `.md` or `.json` file outside the wiki. Exit codes are 0 when clean, 1 for blocking findings, and 2 for invalid arguments, unreadable roots or diffs, or a rejected output destination.
