const std = @import("std");
const core = @import("core");
const adapters = @import("adapters");
const m = core.model;
const Text = m.Text;
const Git = adapters.git.Git;
const Diff = core.impact.Diff;
const Commit = adapters.release_plan.Commit;

const keys = [_]Text{ "Change-Class", "Docs-Impact", "Release-Note", "BREAKING CHANGE", "Affected", "Verification" };

fn issue(out: *m.Result, path: Text, comptime fmt: Text, args: anytype) !void {
    try out.add(.unverified, path, 0, .blocking, .high, fmt, args);
}

pub fn check(io: std.Io, git: Git, path: Text, out: *m.Result) !?Diff {
    const plan = adapters.release_plan.read(out.arena, io, path, &out.preview) catch |err| {
        try issue(out, path, "{s}", .{switch (err) {
            error.Unreadable => "release plan cannot be read",
            error.InvalidJson => "release plan is invalid JSON",
            error.InvalidFields => "release plan fields do not match schema 1",
            error.UnsupportedSchema => "unsupported release plan schema or empty repository",
        }});
        return null;
    };
    if (!m.eq(plan.repository, std.fs.path.basename(git.root))) {
        try issue(out, path, "release plan repository does not match the selected project", .{});
        return null;
    }
    const changes = git.releaseDiff(plan.base_ref, plan.code_head) catch {
        try issue(out, path, "release plan fixed Git range cannot be read from the supplied full hashes", .{});
        return null;
    };
    try checkPaths(path, plan.changed_paths, changes, out);
    try checkCommits(git, path, plan.commits, changes, out);
    return changes;
}

fn checkPaths(path: Text, claimed: []const Text, changes: Diff, out: *m.Result) !void {
    var actual: std.StringHashMapUnmanaged(void) = .empty;
    for (changes.paths.items) |change| try actual.put(out.arena, change.path, {});
    for (claimed) |item| {
        if (!validPath(item)) {
            try issue(out, path, "release plan contains unsafe changed path: {s}", .{item});
        } else if (!actual.remove(item)) {
            try issue(out, path, "release plan changed path is duplicated or absent from Git: {s}", .{item});
        }
    }
    var missing = actual.keyIterator();
    while (missing.next()) |item| try issue(out, path, "release plan omits Git changed path: {s}", .{item.*});
}

fn validPath(path: Text) bool {
    for (path) |c| if (c < 0x20 or c == 0x7f) return false;
    return core.paths.relative(path);
}

fn affectedInDiff(affected: Text, changes: Diff) bool {
    const dir = std.mem.endsWith(u8, affected, "/");
    const path = affected[0 .. affected.len - @intFromBool(dir)];
    if (!validPath(path)) return false;
    if (!dir and changes.contains(path)) return true;
    for (changes.paths.items) |change| {
        if (change.path.len > path.len and change.path[path.len] == '/' and m.starts(change.path, path)) return true;
    }
    return false;
}

fn checkCommits(git: Git, path: Text, claimed: []const Commit, changes: Diff, out: *m.Result) !void {
    var hashes = git.hashes(changes) catch {
        try issue(out, path, "release plan Git commit set cannot be read", .{});
        return;
    };
    var actual: std.StringHashMapUnmanaged(void) = .empty;
    while (hashes.next()) |item| try actual.put(out.arena, item, {});
    for (claimed) |entry| {
        if (!actual.remove(entry.hash)) {
            try issue(out, path, "release plan commit is duplicated or absent from Git: {s}", .{entry.hash});
            continue;
        }
        const data = git.trailers(entry.hash) catch {
            try issue(out, path, "release plan Git trailers cannot be read for {s}", .{entry.hash});
            continue;
        };
        try checkTrailers(git, path, entry, data, changes, out);
    }
    var missing = actual.keyIterator();
    while (missing.next()) |item| try issue(out, path, "release plan omits Git commit: {s}", .{item.*});
}

fn checkTrailers(git: Git, path: Text, entry: Commit, data: ?adapters.git.Trailers, changes: Diff, out: *m.Result) !void {
    const claimed_keys = entry.trailerKeys() orelse return issue(out, path, "release plan trailers must be an object for {s}", .{entry.hash});
    var trailers = data orelse return issue(out, path, "invalid Git trailer output for {s}", .{entry.hash});
    var values: [keys.len]std.ArrayList(Text) = @splat(.empty);
    while (trailers.next()) |trailer| {
        for (keys, 0..) |known, i| {
            if (m.eq(trailer.key, known)) {
                try values[i].append(out.arena, trailer.value);
                break;
            }
        } else try issue(out, path, "unknown Git trailer for {s}: {s}", .{ entry.hash, trailer.key });
    }
    if (values[3].items.len == 0) try trailers.breakingTrailers(out.arena, &values[3]);
    const breaking = trailers.breakingSubject();

    for (claimed_keys) |key| {
        if (!m.oneOf(key, &keys)) try issue(out, path, "unknown release plan trailer for {s}: {s}", .{ entry.hash, key });
    }
    for (keys, values, 0..) |key, list, i| {
        if (!entry.matchesTrailer(key, list.items, i >= 4)) try issue(out, path, "release plan trailer does not match Git for {s}: {s}", .{ entry.hash, key });
    }
    const contract = checkedContract(entry, trailers.message, breaking);
    if (validSingle(values[1].items, &.{"update"}) and !(git.updatesActive(entry.hash) catch false))
        try issue(out, path, "Docs-Impact update without active documentation in {s}", .{entry.hash});
    if (!entry.complete or contract == null or
        (validSingle(values[1].items, &.{"none"}) and (breaking or !m.eq(contract.?, "none") or validSingle(values[0].items, &.{"api"}))) or
        !validSingle(values[0].items, &.{ "api", "behavior", "internal", "build", "docs", "security", "test" }) or
        !validSingle(values[1].items, &.{ "none", "review", "update" }) or
        !validSingle(values[2].items, &.{ "yes", "no" }) or
        breaking != (values[3].items.len != 0) or
        (values[3].items.len != 0 and (values[3].items.len != 1 or values[3].items[0].len == 0)) or
        values[4].items.len == 0 or values[5].items.len == 0)
    {
        try issue(out, path, "release plan commit is incomplete or has invalid Git trailers: {s}", .{entry.hash});
    }
    for (values[4].items) |affected| {
        if (!affectedInDiff(affected, changes)) try issue(out, path, "Affected trailer for {s} names an unsafe path or one absent from the fixed Git diff: {s}", .{ entry.hash, affected });
    }
    for (values[5].items) |claim| {
        if (claim.len == 0) {
            try issue(out, path, "empty Verification trailer for {s}", .{entry.hash});
        } else {
            try out.add(.unverified, path, 0, .advisory, .high, "Verification trailer for {s} has no execution evidence: {s}", .{ entry.hash, claim });
        }
    }
}

// Compare the actual first line and required body, not the preview or a claimed complete bit.
fn checkedContract(entry: Commit, message: Text, breaking: bool) ?Text {
    var lines = std.mem.splitScalar(u8, message, '\n');
    const header = std.mem.trimEnd(u8, lines.first(), "\r");
    const open = std.mem.findScalar(u8, header, '(') orelse return null;
    const end = std.mem.find(u8, header, if (breaking) ")!: " else "): ") orelse return null;
    if (end <= open + 1 or !m.eq(entry.type, header[0..open]) or
        !m.oneOf(entry.type, &.{ "feat", "fix", "docs", "refactor", "perf", "build", "test", "ci", "chore", "revert" }) or
        !m.eq(entry.scope, header[open + 1 .. end]) or !std.ascii.isAlphanumeric(entry.scope[0])) return null;
    for (entry.scope) |c| if (std.ascii.isUpper(c) or (!std.ascii.isAlphanumeric(c) and std.mem.findScalar(u8, "-_.", c) == null)) return null;
    const subject = m.trim(header[end + 3 + @as(usize, @intFromBool(breaking)) ..]);
    if (subject.len == 0 or std.mem.endsWith(u8, subject, ".") or !m.eq(entry.subject, subject)) return null;
    var fields: [3]?Text = @splat(null);
    while (lines.next()) |line| {
        for ([_]Text{ "why:", "what:", "contract:" }, &fields) |prefix, *value| {
            if (!m.starts(line, prefix)) continue;
            const text = m.trim(line[prefix.len..]);
            if (value.* != null or text.len == 0) return null;
            value.* = text;
        }
    }
    if (fields[0] == null or fields[1] == null) return null;
    return fields[2];
}

fn validSingle(actual: []const Text, allowed: []const Text) bool {
    return actual.len == 1 and m.oneOf(actual[0], allowed);
}
