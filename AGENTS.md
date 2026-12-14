# AGENTS.md

## Scope

zig-wiki is an independent standard-library-only Zig 0.17.1 repository. Keep every source file below 500 lines and do not add build dependencies on sibling repositories.

## Safety contract

The scanner is read-only. Only explicit `init` creates missing starter files; it never replaces existing content. The scanner validates metadata paths relative to the project root and resolves page links within that root without following links on disk. `impact` invokes Git with fixed arguments, captures bounded output, and never runs a shell or writes Git state. Reports are deterministic Markdown or JSON. Evidence must never override blocking findings.

CLI error logs belong in user-local storage, never in Wiki pages or report output. Never persist raw argument values, environment dumps, or child output.

## Validation

Run `zig build test` and a line-count check for source files. Avoid broad commands or generated artifacts in the repository.
