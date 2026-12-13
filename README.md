# zig-wiki

Standalone Zig 0.17.1 checks for Markdown wiki repositories. It has no dependency on zigui or other repositories.

```sh
zig build test
zig build run -- check [wiki-root]
zig build run -- check [wiki-root] --json
zig build run -- impact [wiki-root]
zig build run -- report [wiki-root]
```

`check` scans Markdown files for missing relative Markdown links and `code_refs:` paths. It returns 0 when clean and 1 when findings exist. `impact` adds bounded Git log subjects using a child process; it never writes Git state. Reports are sorted by path, line, kind, and detail. Paths are relative and traversal (`..`, absolute paths, and symlink targets) is rejected.
