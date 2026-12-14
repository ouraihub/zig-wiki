const std = @import("std");
const app = @import("use_cases");
const Log = @import("diagnostics").Log;
const eq = std.mem.eql;
const usage =
    \\usage: zig-wiki <command> [options]
    \\  init [--dry-run]                   create a starter Wiki
    \\  check                              validate links and metadata
    \\  impact [--working-tree | --diff BASE..HEAD]  default: last commit
    \\  report [--diff BASE..HEAD | --planned | --release-plan FILE] [--evidence FILE]
    \\  logs [--last | --open | --clean]  manage local failure logs
    \\  --root DIR  --format markdown|json  --output FILE  --verbose
    \\  -h, --help   -V, --version
    \\Example: zig-wiki init, then zig-wiki check
    \\
;

fn fail(log: Log, message: []const u8) noreturn {
    std.Io.File.stderr().writeStreamingAll(log.io, message) catch {};
    log.fail("usage", error.InvalidArguments, 2);
}

pub fn main(init: std.process.Init) !void {
    var log = Log.begin(init, "zig-wiki", @import("cli_options").version);
    const io = init.io;
    const a = init.arena.allocator();
    var args = std.process.Args.Iterator.initAllocator(init.minimal.args, a) catch |err| log.fail("usage", err, 2);
    _ = args.next();
    const cmd = args.next() orelse "--help";
    if (eq(u8, cmd, "logs")) {
        const all = init.minimal.args.toSlice(a) catch |err| log.fail("usage", err, 2);
        return log.manage(all[2..]);
    }
    const stdout = std.Io.File.stdout();
    if (eq(u8, cmd, "--help") or eq(u8, cmd, "-h")) return stdout.writeStreamingAll(io, usage) catch |err| log.fail("output", err, 1);
    if (eq(u8, cmd, "--version") or eq(u8, cmd, "-V")) return stdout.writeStreamingAll(io, "zig-wiki " ++ @import("cli_options").version ++ "\n") catch |err| log.fail("output", err, 1);
    const command = std.meta.stringToEnum(app.Command, cmd) orelse fail(log, usage);
    log.command = @tagName(command);
    var opts = app.Options{ .command = command };
    var verbose = false;
    var format: ?[]const u8 = null;
    while (args.next()) |arg| {
        if (eq(u8, arg, "--help") or eq(u8, arg, "-h")) return stdout.writeStreamingAll(io, usage) catch |err| log.fail("output", err, 1);
        if (eq(u8, arg, "--root")) {
            opts.root = args.next() orelse fail(log, usage);
        } else if (eq(u8, arg, "--diff")) {
            opts.diff = args.next() orelse fail(log, usage);
        } else if (eq(u8, arg, "--format")) {
            format = args.next() orelse fail(log, usage);
        } else if (eq(u8, arg, "--output")) {
            opts.output = args.next() orelse fail(log, usage);
        } else if (eq(u8, arg, "--evidence")) {
            opts.evidence = args.next() orelse fail(log, usage);
        } else if (eq(u8, arg, "--planned") or eq(u8, arg, "--release-plan") or std.mem.startsWith(u8, arg, "--release-plan=")) {
            if (opts.release != null) fail(log, usage);
            opts.release = if (eq(u8, arg, "--planned")) ".zig-release/plan.json" else if (std.mem.startsWith(u8, arg, "--release-plan=")) arg["--release-plan=".len..] else args.next() orelse fail(log, usage);
            if (opts.release.?.len == 0) fail(log, usage);
        } else if (eq(u8, arg, "--dry-run")) opts.dry_run = true else if (eq(u8, arg, "--working-tree")) opts.working_tree = true else if (eq(u8, arg, "--verbose")) verbose = true else fail(log, usage);
    }
    if (format) |f| {
        opts.as_json = eq(u8, f, "json");
        if (!opts.as_json and !eq(u8, f, "markdown")) fail(log, usage);
    }
    if (opts.release != null and opts.diff != null) fail(log, "--diff and --release-plan are mutually exclusive\n");
    if ((opts.working_tree and (command != .impact or opts.diff != null)) or
        (opts.release != null and command != .report) or
        (opts.evidence != null and (command != .report or (opts.diff == null and opts.release == null))) or
        (command == .init and (format != null or opts.output != null or opts.diff != null)) or
        (command != .init and opts.dry_run)) fail(log, usage);
    if (verbose) std.debug.print("zig-wiki: {s}, root={s}\n", .{ cmd, opts.root });
    const report = app.run(io, a, opts) catch |err| {
        const message = switch (err) {
            error.ExpectedProjectRoot => "Use init at the project root, not inside an existing Wiki. Use check to validate an existing Wiki.\n",
            error.NoCommits => "No commits yet. Commit the project before running impact.\n",
            error.IncompleteHistory => "History is incomplete. Fetch the parent commit first.\n",
            error.InvalidRange => "Invalid range. Use --diff BASE..HEAD.\n",
            error.CannotOpenWiki => "Cannot open Wiki. Check --root or run zig-wiki init in your project.\n",
            error.CannotWriteReport => "Choose a new .md or .json file outside the Wiki.\n",
            error.InvalidEvidence => "Check the evidence file, paths and schema.\n",
            error.InvalidExistingWiki => "Existing Wiki needs review. Run zig-wiki check; no files overwritten.\n",
            else => try std.fmt.allocPrint(a, "zig-wiki: {s}; check paths, Git history and zig-wiki --help\n", .{@errorName(err)}),
        };
        std.Io.File.stderr().writeStreamingAll(io, message) catch {};
        log.fail(log.command, err, 2);
    };
    if (report.stdout) |bytes| stdout.writeStreamingAll(io, bytes) catch |err| log.fail("output", err, 1);
    if (report.blocked) log.fail(report.first_blocker, error.BlockingFindings, 1);
}
