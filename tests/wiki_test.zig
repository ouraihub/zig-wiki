const std = @import("std");
const wiki = @import("zig_wiki");
const use_cases = @import("use_cases");
const io = std.testing.io;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;

const Fixture = struct {
    tmp: std.testing.TmpDir,
    arena: std.heap.ArenaAllocator = std.heap.ArenaAllocator.init(std.testing.allocator),

    fn init() Fixture {
        return .{ .tmp = std.testing.tmpDir(.{}) };
    }

    fn deinit(self: *Fixture) void {
        self.arena.deinit();
        self.tmp.cleanup();
    }

    fn write(self: *Fixture, path: []const u8, bytes: []const u8) !void {
        if (std.fs.path.dirnamePosix(path)) |dir| try self.tmp.dir.createDirPath(io, dir);
        try self.tmp.dir.writeFile(io, .{ .sub_path = path, .data = bytes });
    }

    fn scan(self: *Fixture, root: []const u8) !wiki.model.Result {
        const a = self.arena.allocator();
        const path = try self.tmp.dir.realPathFileAlloc(io, root, a);
        const roots = try wiki.paths.Roots.openSelected(a, io, path);
        defer roots.close(io);
        var result = wiki.model.Result{ .arena = a };
        try wiki.scan.scan(io, roots.wiki, roots.repo, roots.nested, &result);
        return result;
    }
};

const active_page =
    \\---
    \\id: current
    \\kind: contract
    \\status: active
    \\owner: tests
    \\updated: 2024-02-29
    \\contract_refs: []
;

test "init previews without writing and preserves edits across repeated runs" {
    var f = Fixture.init();
    defer f.deinit();
    try f.write("src/main.zig", "// entry\n");
    const a = f.arena.allocator();
    const root = try f.tmp.dir.realPathFileAlloc(io, ".", a);
    const preview = try use_cases.run(io, a, .{ .command = .init, .root = root, .dry_run = true });
    try expect(std.mem.find(u8, preview.stdout.?, "Would create wiki/index.md") != null);
    try expectEqual(null, try wiki.paths.kind(io, f.tmp.dir, "wiki"));
    _ = try use_cases.run(io, a, .{ .command = .init, .root = root });
    const result = try f.scan("wiki");
    try expect(!result.blocked);
    try expectEqual(@as(usize, 4), result.files);
    try expectEqualStrings("src/main.zig", result.pages.items[0].code_refs.items[0].value);
    try f.write("wiki/log.md", "# Project notes\n");
    _ = try use_cases.run(io, a, .{ .command = .init, .root = root });
    try expectEqualStrings("# Project notes\n", try f.tmp.dir.readFileAlloc(io, "wiki/log.md", a, .limited(256)));
}

test "partial init fills only missing starter files and rejects unrelated broken links" {
    var f = Fixture.init();
    defer f.deinit();
    const a = f.arena.allocator();
    const root = try f.tmp.dir.realPathFileAlloc(io, ".", a);
    const index = "# Custom\n[Overview](active/overview.md)\n[History](log.md)\n";
    try f.write("wiki/index.md", index ++ "[Other](missing.md)\n");
    try std.testing.expectError(error.InvalidExistingWiki, use_cases.run(io, a, .{ .command = .init, .root = root }));
    try expectEqual(null, try wiki.paths.kind(io, f.tmp.dir, "wiki/log.md"));
    try f.write("wiki/index.md", index);
    _ = try use_cases.run(io, a, .{ .command = .init, .root = root });
    try expect(!(try f.scan("wiki")).blocked);
    try expectEqualStrings(index, try f.tmp.dir.readFileAlloc(io, "wiki/index.md", a, .limited(512)));
    try f.tmp.dir.deleteFile(io, "wiki/index.md");
    try f.write("wiki/active/custom.md", active_page ++ "\ncode_refs: []\nsupersedes: []\n---\n");
    _ = try use_cases.run(io, a, .{ .command = .init, .root = root });
    try expect(!(try f.scan("wiki")).blocked);
}

test "scanner distinguishes missing local links and code references" {
    var fixture = Fixture.init();
    defer fixture.deinit();
    try fixture.write("index.md", "[page](active/page.md)\n");
    try fixture.write("active/ok.md", "ok\n");
    try fixture.write("active/page.md", active_page ++ "\ncode_refs: [absent.zig]\nsupersedes: []\n---\n" ++
        "[good](ok.md) [bad](missing.md) [outside](../../secret.md)\n");
    var result = try fixture.scan(".");
    const links = result.items(.broken_links);
    try expectEqual(@as(usize, 2), links.len);
    try expectEqualStrings("missing local link: missing.md", links[0].detail);
    try expectEqualStrings("missing local link: ../../secret.md", links[1].detail);
    const refs = result.items(.stale_code_refs);
    try expectEqual(@as(usize, 1), refs.len);
    try expectEqualStrings("missing code_ref: absent.zig", refs[0].detail);
    try expectEqual(@as(usize, 1), result.items(.invalid_metadata).len);
    try expect(result.blocked);
}

test "project and wiki roots resolve nested links and repository references identically" {
    var fixture = Fixture.init();
    defer fixture.deinit();
    try fixture.write("build.zig", "// fixture\n");
    try fixture.write("docs/with space.md", "[ignored](missing.md)\n");
    try fixture.write("wiki/index.md", "[page](./active/deep/page.md#title)\n");
    try fixture.write("wiki/active/deep/page.md", active_page ++ "\ncode_refs: [build.zig]\nsupersedes: []\n---\n" ++
        "[Index](../../index.md) [doc](../../../docs/with%20space.md?x=1#title) [site](https://example.org/)\n");
    var project = try fixture.scan(".");
    var nested = try fixture.scan("wiki");
    try expectEqual(@as(usize, 2), project.files);
    try expect(!project.blocked);
    try expect(!nested.blocked);
    try expectEqualStrings(try wiki.report.render(&project, true), try wiki.report.render(&nested, true));
}

test "archive replacement must match in both directions" {
    var fixture = Fixture.init();
    defer fixture.deinit();
    const page = "active/page.md";
    const archived = "archive/old.md";
    const archive_header = "---\nid: old\nstatus: archived\n";
    try fixture.write("index.md", "[current](active/page.md)\n");
    try fixture.write(page, active_page ++ "\ncode_refs: []\nsupersedes: [old]\n---\n");
    try fixture.write(archived, archive_header ++ "replaced_by: current\n---\n");
    const valid = try fixture.scan(".");
    try expect(!valid.blocked);

    try fixture.write(archived, archive_header ++ "replaced_by: wrong\n---\n");
    var broken = try fixture.scan(".");
    const invalid = broken.items(.invalid_metadata);
    try expectEqual(@as(usize, 2), invalid.len);
    try expectEqualStrings("supersedes needs matching archived replaced_by: old", invalid[0].detail);
    try expectEqualStrings("replaced_by needs matching supersedes: wrong", invalid[1].detail);

    try fixture.write(page, active_page ++ "\ncode_refs: []\nsupersedes: []\n---\n");
    try fixture.write(archived, archive_header ++ "replaced_by: current\n---\n");
    var reverse_only = try fixture.scan(".");
    try expectEqualStrings("replaced_by needs matching supersedes: current", reverse_only.items(.invalid_metadata)[0].detail);
}

test "report distinguishes orphans, index omissions, repeated IDs and active replacement conflicts" {
    var fixture = Fixture.init();
    defer fixture.deinit();
    try fixture.write("index.md", "[current](active/current.md)\n");
    try fixture.write("log.md", "# Log\n\n## [2024-02-29] update | current\n## [2023-02-29] update | current\n");
    try fixture.write("active/current.md", active_page ++ "\ncode_refs: []\nsupersedes: [other]\n---\n[other](other.md)\n");
    const other = try std.mem.replaceOwned(u8, fixture.arena.allocator(), active_page ++ "\ncode_refs: []\nsupersedes: []\n---\n", "id: current", "id: other");
    try fixture.write("active/other.md", other);
    try fixture.write("active/unlinked.md", other);
    var result = try fixture.scan(".");
    const orphans = result.items(.orphans);
    try expectEqual(@as(usize, 1), orphans.len);
    try expectEqualStrings("active/unlinked.md", orphans[0].path);
    const conflicts = result.items(.conflicts);
    try expectEqual(@as(usize, 1), conflicts.len);
    try expectEqualStrings("active/current.md", conflicts[0].path);
    const invalid = result.items(.invalid_metadata);
    try expectEqual(@as(usize, 4), invalid.len);
    try expectEqualStrings("log.md", invalid[0].path);
    try expectEqual(@as(usize, 4), invalid[0].line);
    try expectEqualStrings("duplicate id other: active/other.md", invalid[2].detail);
    try expect(result.blocked);
}

test "reports sort findings and escape JSON and Markdown" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var result = wiki.model.Result{ .arena = arena.allocator(), .files = 1 };
    try result.add(.broken_links, "b.md", 2, .blocking, .high, "{s}", .{"x\"y"});
    try result.add(.broken_links, "a.md", 1, .blocking, .high, "{s}", .{"a|<b>\nc"});
    const json = try wiki.report.render(&result, true);
    try expectEqualStrings(json, try wiki.report.render(&result, true));
    try expect(std.mem.indexOf(u8, json, "x\\\"y") != null);
    const a = std.mem.indexOf(u8, json, "a.md").?;
    const b = std.mem.indexOf(u8, json, "b.md").?;
    try expect(a < b);
    const markdown = try wiki.report.render(&result, false);
    try expect(std.mem.indexOf(u8, markdown, "a\\|&lt;b&gt;<br>c") != null);
}

test "malformed release plan preserves preview and page evidence findings" {
    var fixture = Fixture.init();
    defer fixture.deinit();
    try fixture.write("index.md", "[page](active/page.md)\n");
    try fixture.write("active/page.md", active_page ++ "\ncode_refs: []\nsupersedes: []\n---\n");
    try fixture.write("plan.json", "{\"schema\":1,\"changelog_preview\":\"draft notes\"}");
    const arena = fixture.arena.allocator();
    const root = try fixture.tmp.dir.realPathFileAlloc(io, ".", arena);
    const plan = try fixture.tmp.dir.realPathFileAlloc(io, "plan.json", arena);
    const report = try use_cases.run(io, arena, .{ .command = .report, .root = root, .release = plan, .as_json = true });
    try expect(report.blocked);
    const bytes = report.stdout.?;
    try expect(std.mem.find(u8, bytes, "\"diff\":null") != null);
    try expect(std.mem.find(u8, bytes, "release plan fields do not match schema 1") != null);
    try expect(std.mem.find(u8, bytes, "no verified_by commit evidence") != null);
    try expect(std.mem.find(u8, bytes, "\"changelog_preview\":\"draft notes\"") != null);
}
