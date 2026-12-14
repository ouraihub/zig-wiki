const std = @import("std");
const m = @import("model.zig");
const Text = m.Text;
const Field = enum { id, kind, status, owner, updated, code_refs, contract_refs, supersedes, replaced_by, verified_by };

pub fn date(s: Text) bool {
    if (s.len != 10 or s[4] != '-' or s[7] != '-') return false;
    for (s, 0..) |c, i| if (i != 4 and i != 7 and !std.ascii.isDigit(c)) return false;
    const year = std.fmt.parseInt(u16, s[0..4], 10) catch return false;
    const month = std.fmt.parseInt(u8, s[5..7], 10) catch return false;
    const day = std.fmt.parseInt(u8, s[8..], 10) catch return false;
    if (year == 0 or month < 1 or month > 12 or day < 1) return false;
    const leap = year % 4 == 0 and (year % 100 != 0 or year % 400 == 0);
    return day <= @as(u8, switch (month) {
        2 => if (leap) 29 else 28,
        4, 6, 9, 11 => 30,
        else => 31,
    });
}

pub fn logEntry(heading: Text) bool {
    if (heading.len < 14 or heading[0] != '[' or !m.eq(heading[11..13], "] ") or !date(heading[1..11])) return false;
    const entry = heading[13..];
    const separator = std.mem.find(u8, entry, " | ") orelse return false;
    return validId(entry[0..separator]) and validId(entry[separator + 3 ..]);
}

fn validId(s: Text) bool {
    if (s.len == 0) return false;
    for (s) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.findScalar(u8, "-_.", c) == null) return false;
    return true;
}

/// Locate comments and flow separators only outside quoted scalars.
fn delimiter(s: Text, delim: u8) ?usize {
    var quote: u8 = 0;
    var escaped = false;
    for (s, 0..) |c, i| {
        if (escaped) {
            escaped = false;
            continue;
        }
        if (quote == '"' and c == '\\') {
            escaped = true;
            continue;
        }
        if (quote != 0) {
            if (quote == c) quote = 0;
        } else if (c == '"' or c == '\'') {
            quote = c;
        } else if (c == delim and (delim != '#' or i == 0 or std.ascii.isWhitespace(s[i - 1]))) return i;
    }
    return null;
}

fn scalar(a: m.Allocator, s: Text) !?Text {
    if (s.len == 0 or m.oneOf(s, &.{ "null", "~" })) return null;
    if (s[0] == '"') {
        return std.json.parseFromSliceLeaky(Text, a, s, .{}) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => null,
        };
    }
    if (s[0] == '\'') {
        if (s.len < 2 or s[s.len - 1] != '\'') return null;
        const inner = s[1 .. s.len - 1];
        if (std.mem.findScalar(u8, inner, '\'') == null) return inner;
        var chars: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        while (i < inner.len) : (i += 1) {
            if (inner[i] == '\'') {
                i += 1;
                if (i == inner.len or inner[i] != '\'') return null;
            }
            try chars.append(a, inner[i]);
        }
        return chars.items;
    }
    if (std.mem.findAny(u8, s, "[]{}\t\r\x00") != null or std.mem.find(u8, s, ": ") != null or std.mem.findScalar(u8, "&*!|>", s[0]) != null) return null;
    return s;
}

fn list(p: *m.Page, f: Field) ?*m.Refs {
    return switch (f) {
        .code_refs => &p.code_refs,
        .contract_refs => &p.contract_refs,
        .supersedes => &p.supersedes,
        .replaced_by => &p.replaced_by,
        .verified_by => &p.verified_by,
        else => null,
    };
}

fn assign(out: *m.Result, page: *m.Page, f: Field, raw: Text, no: usize, comment: Text) !void {
    const value = (try scalar(out.arena, raw)) orelse "";
    if (m.trim(value).len == 0) return out.invalid(page.path, no, "invalid {s} value", .{@tagName(f)});
    if (list(page, f)) |items| {
        for (items.items) |ref| if (m.eq(ref.value, value)) return out.invalid(page.path, no, "duplicate {s}: {s}", .{ @tagName(f), value });
        try items.append(out.arena, .{ .value = value, .line = no, .purpose = comment });
    } else switch (f) {
        .id => page.id = value,
        .status => page.status = value,
        .kind => page.kind = value,
        .owner => page.owner = value,
        .updated => page.updated = value,
        else => unreachable,
    }
}

/// Returns the line number of the closing delimiter, never searches body text
/// for keys. Archive snapshots without metadata are not current contracts.
pub fn parse(out: *m.Result, page: *m.Page, bytes: Text) !usize {
    const active = m.starts(page.path, "active/");
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    if (!m.eq(std.mem.trimEnd(u8, lines.next() orelse "", " \r"), "---")) {
        if (active) try out.invalid(page.path, 1, "missing front matter", .{});
        return 0;
    }
    var seen: std.EnumSet(Field) = .empty;
    var pending: ?Field = null;
    var indent: ?usize = null;
    var no: usize = 1;
    var closed = false;
    while (lines.next()) |raw| {
        no += 1;
        const end = delimiter(raw, '#') orelse raw.len;
        const line = m.trim(raw[0..end]);
        const comment = if (end == raw.len) "" else m.trim(raw[end + 1 ..]);
        if (line.len == 0) continue;
        const spaces = raw.len - std.mem.trimStart(u8, raw, " ").len;
        if (m.starts(line, "- ")) {
            if (pending == null or raw[spaces] == '\t' or spaces != (indent orelse spaces)) {
                try out.invalid(page.path, no, "unexpected or misaligned list item", .{});
                continue;
            }
            indent = spaces;
            try assign(out, page, pending.?, m.trim(line[2..]), no, comment);
            continue;
        }
        if (pending != null and indent == null) try out.invalid(page.path, no - 1, "empty {s}; use []", .{@tagName(pending.?)});
        pending = null;
        indent = null;
        if (spaces != 0 or raw[0] == '\t') {
            try out.invalid(page.path, no, "unexpected indentation", .{});
            continue;
        }
        if (m.eq(line, "---")) {
            closed = true;
            break;
        }
        const colon = std.mem.findScalar(u8, line, ':') orelse {
            try out.invalid(page.path, no, "expected field: value", .{});
            continue;
        };
        const key = m.trim(line[0..colon]);
        const field = std.meta.stringToEnum(Field, key) orelse {
            try out.invalid(page.path, no, "unknown field: {s}", .{key});
            continue;
        };
        if (seen.contains(field)) {
            try out.invalid(page.path, no, "duplicate field: {s}", .{key});
            continue;
        }
        seen.insert(field);
        const value = m.trim(line[colon + 1 ..]);
        if (list(page, field) == null) {
            try assign(out, page, field, value, no, comment);
        } else if (value.len == 0) {
            pending = field;
        } else if (value[0] == '[' and value[value.len - 1] == ']') {
            var rest = m.trim(value[1 .. value.len - 1]);
            while (rest.len != 0) {
                const comma = delimiter(rest, ',') orelse rest.len;
                try assign(out, page, field, m.trim(rest[0..comma]), no, comment);
                if (comma == rest.len) break;
                rest = m.trim(rest[comma + 1 ..]);
            }
        } else if (field == .verified_by or field == .replaced_by) {
            try assign(out, page, field, value, no, comment);
        } else try out.invalid(page.path, no, "{s} must be a list", .{key});
    }
    if (!closed) try out.invalid(page.path, no, "unterminated front matter", .{});
    for (std.enums.values(Field)) |f| {
        if (f == .verified_by or f == .replaced_by or (!active and f != .id and f != .status)) continue;
        if (!seen.contains(f)) try out.invalid(page.path, 1, "missing field: {s}", .{@tagName(f)});
    }
    if (!validId(page.id)) try out.invalid(page.path, 1, "invalid id: {s}", .{page.id});
    if (seen.contains(.updated) and !date(page.updated)) try out.invalid(page.path, 1, "invalid updated date: {s}", .{page.updated});
    if (if (active) !m.oneOf(page.status, &.{ "active", "draft" }) else !page.archived()) {
        try out.invalid(page.path, 1, "status invalid for location: {s}", .{page.status});
    }
    if (active and page.replaced_by.items.len != 0) try out.invalid(page.path, 1, "current page cannot be replaced_by another", .{});
    return no;
}
