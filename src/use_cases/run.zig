const std = @import("std");
const core = @import("core");
const adapters = @import("adapters");
const m = core.model;
const Range = core.impact.Range;
const Diff = core.impact.Diff;
const Git = adapters.git.Git;
const release_plan = @import("release_plan.zig");

pub const scan = @import("scan.zig");
pub const Command = enum { init, check, impact, report };
pub const Options = struct {
    command: Command,
    root: m.Text = ".",
    diff: ?m.Text = null,
    output: ?m.Text = null,
    release: ?m.Text = null,
    as_json: bool = false,
    dry_run: bool = false,
    working_tree: bool = false,
    evidence: ?m.Text = null,
};

const Report = struct { stdout: ?m.Text, blocked: bool, first_blocker: m.Text = "scan" };

pub fn run(io: std.Io, arena: m.Allocator, options: Options) !Report {
    if (options.command == .init) return .{ .stdout = try @import("initialize.zig").run(arena, io, options.root, options.dry_run), .blocked = false };
    const range = if (options.diff) |d| try Range.parse(d) else null;
    const roots = adapters.paths.Roots.openSelected(arena, io, options.root) catch return error.CannotOpenWiki;
    defer roots.close(io);
    var result = m.Result{ .arena = arena };
    scan.scan(io, roots.wiki, roots.repo, roots.nested, &result) catch return error.CannotScanWiki;
    const git = Git{ .io = io, .arena = arena, .root = roots.repo_path };
    const fixed: ?Diff = if (options.release) |path| try release_plan.check(io, git, path, &result) else if (range) |r|
        git.diff(r) catch return error.CannotReadDiff
    else if (options.command == .impact) try git.latest(options.working_tree) else null;
    if (fixed) |changes| result.range = changes.range;
    if (fixed != null or options.command == .report) {
        verify(git, &result, if (options.working_tree) null else if (fixed) |changes| changes.head else null) catch return error.CannotReadVerification;
    }
    if (fixed) |changes| try changes.analyze(&result);
    if (options.evidence) |path| try @import("evidence.zig").apply(io, &result, path);
    const rendered = try adapters.report.render(&result, options.as_json);
    var report = Report{ .stdout = rendered, .blocked = result.blocked };
    if (options.output) |path| {
        adapters.paths.output(io, roots.wiki, path, rendered) catch return error.CannotWriteReport;
        report.stdout = null;
    }
    if (result.blocked) {
        for (std.enums.values(m.Section)) |section| {
            for (result.items(section)) |item| if (item.severity == .blocking) {
                report.first_blocker = @tagName(section);
                return report;
            };
        }
    }
    return report;
}

fn verify(git: Git, out: *m.Result, head: ?m.Text) !void {
    var known: std.StringHashMapUnmanaged(?m.Text) = .empty;
    for (out.pages.items) |*p| {
        if (!m.starts(p.path, "active/")) continue;
        if (p.verified_by.items.len == 0) try out.add(.unverified, p.path, 1, .advisory, .high, "no verified_by commit evidence", .{});
        for (p.verified_by.items) |item| {
            const entry = try known.getOrPut(out.arena, item.value);
            if (!entry.found_existing) entry.value_ptr.* = if (core.impact.hash(item.value)) try git.resolve(item.value) else null;
            if (entry.value_ptr.*) |full| {
                if (head) |h| {
                    if (m.eq(full, h)) p.verified_head = true;
                }
            } else try out.add(.unverified, p.path, item.line, .advisory, .high, "verified_by not a known commit: {s}", .{item.value});
        }
    }
}
