const std = @import("std");
const m = @import("core").model;
const paths = @import("paths.zig");
const Text = m.Text;
const Value = std.json.Value;

pub const Commit = struct {
    hash: Text,
    type: Text,
    scope: Text,
    subject: Text,
    trailers: Value,
    complete: bool,

    pub fn trailerKeys(self: Commit) ?[]const Text {
        return if (self.trailers == .object) self.trailers.object.keys() else null;
    }

    pub fn matchesTrailer(self: Commit, key: Text, actual: []const Text, repeated: bool) bool {
        const claim = self.trailers.object.get(key) orelse return false;
        if (!repeated) return switch (claim) {
            .null => actual.len == 0,
            .string => actual.len == 1 and m.eq(claim.string, actual[0]),
            else => false,
        };
        if (claim != .array or claim.array.items.len != actual.len) return false;
        for (claim.array.items, actual) |item, expected| {
            if (item != .string or !m.eq(item.string, expected)) return false;
        }
        return true;
    }
};

pub const Plan = struct {
    schema: Value,
    repository: Text,
    base_ref: ?Text,
    code_head: Text,
    changed_paths: []const Text,
    commits: []const Commit,
};

pub fn read(arena: m.Allocator, io: std.Io, path: Text, preview_out: *?Text) error{ Unreadable, InvalidJson, InvalidFields, UnsupportedSchema }!Plan {
    const bytes = paths.readPlan(arena, io, path) catch return error.Unreadable;
    const value = std.json.parseFromSliceLeaky(Value, arena, bytes, .{}) catch return error.InvalidJson;
    if (value == .object) if (value.object.get("changelog_preview")) |preview| {
        if (preview == .string) preview_out.* = preview.string;
    };
    const plan = std.json.parseFromValueLeaky(Plan, arena, value, .{ .ignore_unknown_fields = true }) catch return error.InvalidFields;
    if (plan.schema != .integer or plan.schema.integer != 1 or plan.repository.len == 0) return error.UnsupportedSchema;
    return plan;
}
