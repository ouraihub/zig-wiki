const std = @import("std");

fn greet(io: std.Io, output: std.Io.File) !void {
    try output.writeStreamingAll(io, "Hello, Wiki!\n");
}

pub fn main(init: std.process.Init) !void {
    try greet(init.io, .stdout());
}

test "greeting includes a newline" {
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const io = std.testing.io;
    const file = try dir.dir.createFile(io, "message", .{});
    defer file.close(io);
    try greet(io, file);
    const bytes = try dir.dir.readFileAlloc(io, "message", std.testing.allocator, .limited(64));
    defer std.testing.allocator.free(bytes);
    try std.testing.expectEqualStrings("Hello, Wiki!\n", bytes);
}
