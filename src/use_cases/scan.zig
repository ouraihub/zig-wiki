const std = @import("std");
const core = @import("core");
const m = core.model;
const meta = core.metadata;
const paths = @import("adapters").paths;

/// Collect pages only under the Wiki root. Link and metadata checks use the
/// repository handle, while finding paths remain relative to the Wiki.
pub fn scan(io: std.Io, wiki_root: std.Io.Dir, repo_root: std.Io.Dir, nested: bool, out: *m.Result) !void {
    try collect(io, wiki_root, "", out);
    try validate(io, repo_root, nested, out);
}

/// Validate the proposed tree before init writes any missing templates.
pub fn validate(io: std.Io, repo_root: std.Io.Dir, nested: bool, out: *m.Result) !void {
    std.sort.heap(m.Page, out.pages.items, {}, lessByPath);
    for (out.pages.items) |p| {
        try links(io, repo_root, nested, p, out);
        if (m.eq(p.path, "log.md")) try checkLog(p, out);
    }
    try refs(io, repo_root, out);
}

fn lessByPath(_: void, a: m.Page, b: m.Page) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

pub fn collect(io: std.Io, dir: std.Io.Dir, prefix: m.Text, out: *m.Result) !void {
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (std.ascii.eqlIgnoreCase(entry.name, ".git")) continue;
        const is_page = entry.kind == .file and std.ascii.endsWithIgnoreCase(entry.name, ".md");
        if (entry.kind != .directory and !is_page) continue;
        const a = out.arena;
        const path = if (prefix.len == 0) try a.dupe(u8, entry.name) else try std.fmt.allocPrint(a, "{s}/{s}", .{ prefix, entry.name });
        if (entry.kind == .directory) {
            var child = try paths.child(io, dir, entry.name);
            defer child.close(io);
            try collect(io, child, path, out);
            continue;
        }
        const bytes = paths.read(a, io, dir, entry.name) catch |err| {
            try out.invalid(path, 0, "cannot read page: {s}", .{@errorName(err)});
            continue;
        };
        out.files += 1;
        var page = m.Page{ .path = path, .bytes = bytes };
        _ = try meta.parse(out, &page, bytes);
        try out.pages.append(a, page);
    }
}

fn linkTarget(a: m.Allocator, dir: m.Text, raw: m.Text) !?m.Text {
    const end = std.mem.findAny(u8, raw, "#?") orelse raw.len;
    const target = raw[0..end];
    if (target.len == 0 or std.ascii.startsWithIgnoreCase(target, "https://") or
        std.ascii.startsWithIgnoreCase(target, "http://") or
        std.ascii.startsWithIgnoreCase(target, "mailto:")) return null;
    const decoded = if (std.mem.findScalar(u8, target, '%') != null)
        std.Uri.percentDecodeInPlace(try a.dupe(u8, target))
    else
        target;
    if (decoded[0] == '/') return error.UnsafeLink;
    // Validate before normalization so a forbidden component cannot be canceled by '..'.
    var components = std.mem.tokenizeScalar(u8, decoded, '/');
    while (components.next()) |part| {
        if (m.oneOf(part, &.{ ".", ".." })) continue;
        if (!core.paths.relative(part)) return error.UnsafeLink;
    }
    return try std.fs.path.resolveAllocPosix(a, &.{ dir, decoded });
}

fn links(io: std.Io, repo_root: std.Io.Dir, nested: bool, page: m.Page, out: *m.Result) !void {
    const is_index = m.eq(page.path, "index.md");
    const repo_path = if (nested) try std.fmt.allocPrint(out.arena, "wiki/{s}", .{page.path}) else page.path;
    const dir = std.fs.path.dirnamePosix(repo_path) orelse "";
    var lines = std.mem.splitScalar(u8, page.bytes, '\n');
    var no: usize = 1;
    while (lines.next()) |line| : (no += 1) {
        var pos: usize = 0;
        while (std.mem.indexOfPos(u8, line, pos, "](")) |open| {
            const start = open + 2;
            const end = std.mem.indexOfScalarPos(u8, line, start, ')') orelse break;
            pos = end + 1;
            const raw = m.trim(line[start..end]);
            const target = (linkTarget(out.arena, dir, raw) catch |err| switch (err) {
                error.UnsafeLink => "",
                else => return err,
            }) orelse continue;
            const wiki_path = if (!nested) target else if (m.starts(target, "wiki/")) target[5..] else "";
            var found = false;
            for (out.pages.items) |*linked| {
                if (!m.eq(linked.path, wiki_path)) continue;
                found = true;
                if (m.eq(linked.path, page.path)) break;
                if (is_index) {
                    if (linked.indexed) try out.invalid(page.path, no, "duplicate index entry: {s}", .{wiki_path});
                    linked.indexed = true;
                    if (m.starts(linked.path, "archive/") and !std.ascii.endsWithIgnoreCase(m.trim(line[end + 1 ..]), "(historical)")) {
                        try out.invalid(page.path, no, "mark indexed archive as (historical): {s}", .{wiki_path});
                    }
                }
                if (is_index or page.current()) linked.inbound = true;
                break;
            }
            if (!found and !m.eq(target, ".") and try paths.kind(io, repo_root, target) == null) {
                try out.add(.broken_links, page.path, no, .blocking, .high, "missing local link: {s}", .{raw});
            }
        }
    }
}

fn checkLog(page: m.Page, out: *m.Result) !void {
    var lines = std.mem.splitScalar(u8, page.bytes, '\n');
    var no: usize = 1;
    while (lines.next()) |raw| : (no += 1) {
        const line = m.trim(raw);
        if (!m.starts(line, "## ")) continue;
        if (!meta.logEntry(line[3..])) try out.invalid(page.path, no, "expected log heading: ## [YYYY-MM-DD] <operation> | <id>", .{});
    }
}

fn refs(io: std.Io, repo_root: std.Io.Dir, out: *m.Result) !void {
    var ids: std.StringHashMapUnmanaged(m.Page) = .empty;
    for (out.pages.items) |*p| {
        if (p.id.len != 0) {
            const entry = try ids.getOrPut(out.arena, p.id);
            if (entry.found_existing) {
                try out.invalid(p.path, 1, "duplicate id {s}: {s}", .{ p.id, entry.value_ptr.path });
            } else entry.value_ptr.* = p.*;
        }
        if (p.current() and !p.indexed)
            try out.invalid(p.path, 1, "active page is not listed by index.md", .{});
        if (p.current() and !p.inbound)
            try out.add(.orphans, p.path, 1, .blocking, .medium, "no incoming link from index.md or another active page", .{});
        for ([_]*m.Refs{ &p.code_refs, &p.contract_refs }, 0..) |items, idx| for (items.items) |*r| {
            const k = std.mem.trimEnd(u8, r.value, "/");
            const kind = try paths.kind(io, repo_root, k);
            r.directory = kind == .directory;
            if (kind == null or (r.value.len != k.len and !r.directory)) {
                try out.add(.stale_code_refs, p.path, r.line, .blocking, .high, "missing {s}: {s}", .{ if (idx == 0) "code_ref" else "contract_ref", r.value });
            } else if (idx == 0 and r.directory and r.purpose.len == 0) {
                try out.invalid(p.path, r.line, "directory code_ref needs a purpose comment: {s}", .{r.value});
            }
        };
    }
    for (out.pages.items) |p| {
        for (p.supersedes.items) |s| {
            if (ids.get(s.value)) |q| {
                if (q.archived() and hasRef(q.replaced_by, p.id)) continue;
                if (p.current() and q.current() and !m.eq(p.id, q.id)) {
                    try out.add(.conflicts, p.path, s.line, .blocking, .high, "supersedes {s}, which is still active in {s}; review which contract is current", .{ q.id, q.path });
                    continue;
                }
            }
            try out.invalid(p.path, s.line, "supersedes needs matching archived replaced_by: {s}", .{s.value});
        }
        for (p.replaced_by.items) |r| {
            if (ids.get(r.value)) |q| {
                if (p.archived() and !m.eq(p.id, q.id) and hasRef(q.supersedes, p.id)) continue;
            }
            try out.invalid(p.path, r.line, "replaced_by needs matching supersedes: {s}", .{r.value});
        }
    }
}

fn hasRef(refs_list: m.Refs, id: m.Text) bool {
    for (refs_list.items) |ref| if (m.eq(ref.value, id)) return true;
    return false;
}
