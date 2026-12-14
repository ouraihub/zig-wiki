const std = @import("std");
const use_cases = @import("use_cases");

const usage = "usage: zig-wiki <check|impact|report> [--root path] [--diff base..head] [--format markdown|json] [--output path] [--release-plan path]\n";

fn bad(init: std.process.Init, message: []const u8) !void {
    try std.Io.File.stderr().writeStreamingAll(init.io, message);
    std.process.exit(2);
}

pub fn main(init: std.process.Init) !void {
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, init.gpa);
    defer args.deinit();
    _ = args.next();
    const command = std.meta.stringToEnum(use_cases.Command, args.next() orelse return bad(init, usage)) orelse
        return bad(init, usage);
    var options = use_cases.Options{ .command = command };
    var format: []const u8 = "markdown";
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--root")) {
            options.root = args.next() orelse return bad(init, usage);
        } else if (std.mem.eql(u8, arg, "--diff")) {
            options.diff = args.next() orelse return bad(init, usage);
        } else if (std.mem.eql(u8, arg, "--format")) {
            format = args.next() orelse return bad(init, usage);
        } else if (std.mem.eql(u8, arg, "--output")) {
            options.output = args.next() orelse return bad(init, usage);
        } else if (std.mem.eql(u8, arg, "--release-plan")) {
            options.release = args.next() orelse return bad(init, usage);
        } else if (std.mem.startsWith(u8, arg, "--release-plan=")) {
            options.release = arg[15..];
        } else return bad(init, usage);
    }
    options.as_json = std.mem.eql(u8, format, "json");
    if ((!options.as_json and !std.mem.eql(u8, format, "markdown")) or
        (command == .impact and options.diff == null) or
        (options.release != null and command != .report)) return bad(init, usage);
    if (options.release != null and options.diff != null) return bad(init, "--diff and --release-plan are mutually exclusive\n");

    const report = use_cases.run(init.io, init.arena.allocator(), options) catch |err| return bad(init, switch (err) {
        error.InvalidRange => "invalid diff range\n",
        error.CannotOpenWiki => "cannot open wiki root\n",
        error.CannotScanWiki => "cannot scan wiki\n",
        error.CannotReadDiff => "git diff cannot be read\n",
        error.CannotReadVerification => "git verification cannot be read\n",
        error.CannotWriteReport => "cannot write report output\n",
        else => return err,
    });
    if (report.stdout) |bytes| try std.Io.File.stdout().writeStreamingAll(init.io, bytes);
    if (report.blocked) std.process.exit(1);
}
