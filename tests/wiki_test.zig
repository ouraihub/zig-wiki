const std = @import("std");
const wiki = @import("zig_wiki");

test "scanner finds missing local references" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "page.md", .data = "[good](ok.md) [bad](missing.md)\ncode_refs: absent.zig\n" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "ok.md", .data = "ok\n" });
    var result = wiki.model.Result{};
    defer result.deinit(std.testing.allocator);
    try wiki.scan.scanFile(std.testing.allocator, std.testing.io, tmp.dir, "page.md", &result);
    try std.testing.expectEqual(@as(usize, 2), result.findings.items.len);
}

test "reports are deterministic and escaped" {
    var result = wiki.model.Result{ .files = 1 };
    defer result.deinit(std.testing.allocator);
    try result.findings.append(std.testing.allocator, .{ .path = try std.testing.allocator.dupe(u8, "a.md"), .line = 2, .kind = .missing_link, .detail = try std.testing.allocator.dupe(u8, "x\"y") });
    const output = try wiki.report.json(std.testing.allocator, &result);
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(u8, output, "x\\\"y") != null);
}
