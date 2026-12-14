const std = @import("std");
const m = @import("model.zig");
const Text = m.Text;

pub const Range = struct {
    base: Text,
    head: Text,

    pub fn parse(value: Text) !Range {
        const sep = std.mem.find(u8, value, "..") orelse return error.InvalidRange;
        const base = value[0..sep];
        const head = value[sep + 2 ..];
        if (!safeRevision(base) or !safeRevision(head)) return error.InvalidRange;
        return .{ .base = base, .head = head };
    }
};

pub fn safeRevision(value: Text) bool {
    if (value.len == 0 or value.len > 512 or value[0] == '-' or value[0] == '.' or std.mem.find(u8, value, "..") != null) return false;
    for (value) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.findScalar(u8, "_-/.~^", c) == null) return false;
    return true;
}

pub fn hash(value: Text) bool {
    if (value.len < 4 or value.len > 64) return false;
    for (value) |c| if (!std.ascii.isHex(c)) return false;
    return true;
}

const Change = struct { path: Text, status: Text };
pub const Diff = struct {
    head: Text,
    range: Text,
    paths: std.ArrayList(Change) = .empty,

    pub fn contains(self: Diff, path: Text) bool {
        for (self.paths.items) |change| if (m.eq(change.path, path)) return true;
        return false;
    }

    pub fn analyze(self: Diff, out: *m.Result) !void {
        for (self.paths.items) |change| {
            var covered = false;
            for (out.pages.items) |page| {
                if (!page.current()) continue;
                for ([_]m.Refs{ page.code_refs, page.contract_refs }, 0..) |refs, i| {
                    for (refs.items) |ref| {
                        const key = std.mem.trimEnd(u8, ref.value, "/");
                        const under = (ref.directory or ref.value.len != key.len) and key.len != 0 and change.path.len > key.len and change.path[key.len] == '/' and m.starts(change.path, key);
                        if (!under and !m.eq(change.path, key)) continue;
                        covered = true;
                        const why = if (i == 1) "contract_refs" else if (under) "directory ownership" else "code_refs";
                        try out.add(.affected_pages, page.path, ref.line, .advisory, .high, "{s} {s} matches {s}: {s}", .{ change.status, change.path, why, ref.value });
                        if (!page.verified_head) try out.add(.stale_code_refs, page.path, ref.line, .advisory, .medium, "{s} changed; check against diff head before relying on this page", .{change.path});
                        break;
                    }
                }
            }
            if (!covered and requiresDocs(change.path)) try out.add(.missing_docs, change.path, 0, .blocking, .medium, "{s}: no active code_refs or contract_refs match; review public impact", .{change.status});
        }
    }
};

fn requiresDocs(path: Text) bool {
    if (m.starts(path, "wiki/") or m.starts(path, "tests/") or m.starts(path, "test/")) return false;
    if (m.starts(path, "docs/") or m.starts(path, "contracts/") or m.starts(path, "api/")) return true;
    const name = std.fs.path.basenamePosix(path);
    if (m.oneOf(name, &.{ "Makefile", "CMakeLists.txt", "Dockerfile" })) return true;
    for ([_]Text{ ".zig", ".zon", ".c", ".h", ".cpp", ".hpp", ".rs", ".sh", ".bat", ".ps1", ".py", ".js", ".ts", ".json", ".toml", ".yaml", ".yml", ".proto" }) |ext| if (std.ascii.endsWithIgnoreCase(name, ext)) return true;
    return false;
}
