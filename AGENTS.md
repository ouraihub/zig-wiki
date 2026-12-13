# AGENTS.md

For the ecosystem pilot, first read `../zigui/docs/17-Zig应用生态统一实施任务列表.md` (接手先读 and latest checkpoint). Record W-series changes, test results, blockers and next actions there before handoff. This is a maintainer responsibility, not a CLI write operation or build dependency.

## Scope

zig-wiki is an independent standard-library-only Zig 0.17.1 repository. Keep every source file below 500 lines and do not add build dependencies on sibling repositories.

## Safety contract

The scanner is read-only. It accepts a wiki root, scans Markdown files, and only opens safe relative paths. It rejects absolute paths and `..` traversal. `impact` invokes `git -C <root> log` with fixed arguments, captures bounded output, and never runs a shell or writes Git state. Reports are deterministic Markdown or JSON.

## Validation

Run `zig build test` and a line-count check for source files. Avoid broad commands or generated artifacts in the repository.
