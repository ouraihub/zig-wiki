const std = @import("std");
const paths = @import("adapters").paths;
const m = @import("core").model;
const scan = @import("scan.zig");
const metadata = @import("core").metadata;
const Io = std.Io;

fn find(result: *m.Result, path: m.Text) ?m.Text {
    for (result.pages.items) |page| if (m.eq(page.path, path)) return page.bytes;
    return null;
}

fn propose(result: *m.Result, path: m.Text, body: m.Text) !void {
    if (find(result, path) != null) return;
    var page = m.Page{ .path = path, .bytes = body };
    _ = try metadata.parse(result, &page, body);
    try result.pages.append(result.arena, page);
}

pub fn run(a: m.Allocator, io: Io, root: m.Text, dry: bool) !m.Text {
    const project = try paths.open(io, root, null);
    defer project.close(io);
    const real = try project.realPathFileAlloc(io, ".", a);
    if (std.ascii.eqlIgnoreCase(std.fs.path.basename(real), "wiki"))
        return error.ExpectedProjectRoot;
    var buf = Io.Writer.Allocating.init(a);
    const out = &buf.writer;
    const existing = try paths.kind(io, project, "wiki");
    if (existing != null and existing != .directory) return error.UnsafeDirectory;
    var result = m.Result{ .arena = a };
    if (existing != null) {
        const w = try paths.child(io, project, "wiki");
        defer w.close(io);
        for ([_]m.Text{ "active", "schema" }) |sub| {
            if (try paths.kind(io, w, sub)) |kind| if (kind != .directory) return error.UnsafeDirectory;
        }
        for ([_]m.Text{ "log.md", "index.md", "active/overview.md", "schema/AGENTS.md" }) |name| {
            if (try paths.kind(io, w, name)) |kind| if (kind != .file) return error.UnsafePage;
        }
        try scan.collect(io, w, "", &result);
    }
    const original = result.pages.items.len;
    const index = find(&result, "index.md");
    var generate = index == null;
    if (index) |text| {
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            if (std.mem.find(u8, line, "](active/overview.md)") != null or
                std.mem.find(u8, line, "](./active/overview.md)") != null) generate = true;
        }
    }
    const seconds = std.time.epoch.EpochSeconds{ .secs = @intCast(Io.Timestamp.now(io, .real).toSeconds()) };
    const y = seconds.getEpochDay().calculateYearDay();
    const d = y.calculateMonthDay();
    const date = try std.fmt.allocPrint(a, "{d}-{d:0>2}-{d:0>2}", .{ y.year, d.month.numeric(), d.day_index + 1 });
    if (generate) {
        var refs = Io.Writer.Allocating.init(a);
        try refs.writer.writeAll("code_refs:");
        var count: usize = 0;
        for ([_]m.Text{ "build.zig", "build.zig.zon", "src/main.zig", "src/root.zig", "main.zig", "zig-publish.json", "zig-release.json" }) |file| {
            if (m.starts(file, "src/") and try paths.kind(io, project, "src") != .directory) continue;
            if (try paths.kind(io, project, file) == .file) {
                try refs.writer.print("\n  - {s}", .{file});
                count += 1;
            }
        }
        if (count == 0) try refs.writer.writeAll(" []");
        const page = try std.fmt.allocPrint(a, "---\nid: project.overview\nkind: overview\nstatus: active\nowner: maintainers\nupdated: {s}\n{s}\ncontract_refs: []\nsupersedes: []\nverified_by: []\n---\n\n# Project overview\n\nDescribe current behavior, ownership and verification here. Detected paths alone are not proof.\n", .{ date, refs.written() });
        try propose(&result, "active/overview.md", page);
    }
    if (index == null) {
        var listing = Io.Writer.Allocating.init(a);
        try listing.writer.writeAll("# Project Wiki\n\n- [Log](log.md)\n");
        for (result.pages.items) |p| {
            if (p.current()) try listing.writer.print("- [{s}]({s})\n", .{ p.id, p.path });
        }
        try propose(&result, "index.md", listing.written());
    }
    try propose(&result, "log.md", try std.fmt.allocPrint(a, "# Wiki log\n\n## [{s}] initialize | wiki.index\n\nInitialized Wiki maintenance.\n", .{date}));
    try propose(&result, "schema/AGENTS.md", "# Wiki maintenance\n\nRead the index and active contracts before edits. Check source paths, update affected pages, run zig-wiki check and append real evidence to the log. Keep sources read-only.\n");
    // validate sorts pages, so keep a separate list of exactly the new files.
    const added = try a.dupe(m.Page, result.pages.items[original..]);
    try scan.validate(io, project, true, &result);
    if (result.blocked) return error.InvalidExistingWiki;
    if (added.len != 0 and !dry) {
        if (existing == null) try project.createDir(io, "wiki", .default_dir);
        const w = try paths.child(io, project, "wiki");
        defer w.close(io);
        for (added) |p| {
            const sub = std.fs.path.dirnamePosix(p.path);
            if (sub) |s| if (try paths.kind(io, w, s) == null) try w.createDir(io, s, .default_dir);
            const parent = if (sub) |s| try paths.child(io, w, s) else w;
            defer if (sub != null) parent.close(io);
            var pending = try parent.createFileAtomic(io, std.fs.path.basenamePosix(p.path), .{});
            defer pending.deinit(io);
            try pending.file.writeStreamingAll(io, p.bytes);
            try pending.link(io);
        }
    }
    for (added) |p| try out.print("{s} wiki/{s}\n", .{ if (dry) "Would create" else "Created", p.path });
    if (buf.written().len == 0) try out.writeAll("Wiki already initialized. No files changed.\n");
    try out.writeAll(if (dry) "Preview only. Next: zig-wiki init\n" else "Next: zig-wiki check\n");
    return buf.toOwnedSlice();
}
