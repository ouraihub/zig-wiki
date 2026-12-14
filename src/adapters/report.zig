const std = @import("std");
const m = @import("core").model;

fn escape(w: *std.Io.Writer, text: m.Text) !void {
    for (text) |c| switch (c) {
        '\n' => try w.writeAll("<br>"),
        '\r' => {},
        '&' => try w.writeAll("&amp;"),
        '<' => try w.writeAll("&lt;"),
        '>' => try w.writeAll("&gt;"),
        '|', '\\', '`', '*', '_', '[', ']' => {
            try w.writeByte('\\');
            try w.writeByte(c);
        },
        else => if (c < 32) try w.writeByte(' ') else try w.writeByte(c),
    };
}

pub fn render(result: *m.Result, as_json: bool) !m.Text {
    var buffer = std.Io.Writer.Allocating.init(result.arena);
    defer buffer.deinit();
    const w = &buffer.writer;
    if (as_json) {
        try w.print("{{\"files\":{d},\"blocking\":{},\"diff\":", .{ result.files, result.blocked });
        try std.json.Stringify.value(result.range, .{}, w);
    } else {
        try w.print("# zig-wiki report\n\nFiles scanned: {d} | Blocking: {}\n", .{ result.files, result.blocked });
        if (result.range) |range| try w.print("\nDiff: `{s}`\n", .{range});
    }
    for (std.enums.values(m.Section)) |section| {
        const items = result.items(section);
        std.sort.heap(m.Finding, items, {}, m.Finding.lessThan);
        if (as_json) {
            try w.print(",\"{s}\":", .{@tagName(section)});
            try std.json.Stringify.value(items, .{ .emit_null_optional_fields = false }, w);
            continue;
        }
        if (items.len == 0) continue;
        try w.print("\n## {s} ({d})\n\n", .{ @tagName(section), items.len });
        try w.writeAll("| Path | Line | Severity | Confidence | Reason |\n| --- | ---: | --- | --- | --- |\n");
        for (items) |item| {
            try w.writeAll("| ");
            try escape(w, item.path);
            try w.print(" | {d} | {s} | {s} | ", .{ item.line, @tagName(item.severity), @tagName(item.confidence) });
            try escape(w, item.detail);
            try w.writeAll(" |\n");
        }
    }
    if (result.evidence) |e| {
        if (as_json) {
            try w.writeAll(",\"evidence\":");
            try std.json.Stringify.value(e, .{}, w);
        } else try w.print("\nEvidence: {d} reviewed, {d} verified, {d} outdated.\n", .{ e.reviewed, e.verified, e.outdated });
    }
    if (result.preview) |preview| {
        if (as_json) {
            try w.writeAll(",\"changelog_preview\":");
            try std.json.Stringify.value(preview, .{}, w);
        } else {
            try w.writeAll("\n## changelog_preview (display only, untrusted)\n\n> ");
            try escape(w, preview);
            try w.writeByte('\n');
        }
    }
    if (as_json) try w.writeAll("}\n");
    return buffer.toOwnedSlice();
}
