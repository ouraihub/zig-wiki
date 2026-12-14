//! An explicit review file annotates advisory findings only. Never execute its commands.
const std = @import("std");
const paths = @import("adapters").paths;
const m = @import("core").model;
const Text = m.Text;
const Review = struct {
    scope: struct { range: Text },
    references: []const struct { page: Text, target: Text, decision: Text, page_sha256: Text = "" } = &.{},
    verification: []const struct { commit: Text, command: Text, exit_code: i32, log: Text, sha256: Text } = &.{},
};

fn matches(bytes: Text, hex: Text) bool {
    var sum: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &sum, .{});
    return m.eq(&std.fmt.bytesToHex(sum, .lower), hex);
}

pub fn apply(io: std.Io, result: *m.Result, file: Text) !void {
    const a = result.arena;
    const bytes = paths.readPlan(a, io, file) catch return error.InvalidEvidence;
    const review = std.json.parseFromSliceLeaky(Review, a, bytes, .{ .ignore_unknown_fields = true }) catch return error.InvalidEvidence;
    result.evidence = .{ .outdated = review.references.len + review.verification.len };
    const stats = &result.evidence.?;
    if (result.blocked or !m.eq(result.range orelse return, review.scope.range)) return;
    for (review.references) |entry| {
        if (!m.eq(entry.decision, "confirmed")) continue;
        for (result.pages.items) |page| {
            if (!page.current() or !m.eq(entry.page, page.path) or !matches(page.bytes, entry.page_sha256)) continue;
            for (result.items(.stale_code_refs)) |*item| {
                if (item.rule != .changed_reference or item.severity != .advisory or item.evidence_matched != null) continue;
                if (!m.eq(item.path, entry.page) or !m.eq(item.target.?, entry.target)) continue;
                item.evidence_matched = true;
                item.detail = try std.fmt.allocPrint(a, "reviewed: {s}", .{entry.target});
                stats.reviewed += 1;
                break;
            }
            break;
        }
    }
    const dir = try paths.open(io, std.fs.path.dirname(file) orelse ".", null);
    defer dir.close(io);
    for (review.verification) |entry| {
        if (entry.exit_code != 0 or !@import("core").paths.component(entry.log)) continue;
        for (result.items(.unverified)) |*item| {
            if (item.rule != .verification_claim or item.severity != .advisory or item.evidence_matched != null) continue;
            if (m.eq(item.commit.?, entry.commit) and m.eq(item.command.?, entry.command)) {
                const log = paths.read(a, io, dir, entry.log) catch break;
                if (!matches(log, entry.sha256)) break;
                item.evidence_matched = true;
                item.detail = try std.fmt.allocPrint(a, "verification log matched for {s}: {s}", .{ entry.commit, entry.command });
                stats.verified += 1;
                break;
            }
        }
    }
    stats.outdated -= stats.reviewed + stats.verified;
}
