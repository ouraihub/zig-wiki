const std = @import("std");
const m = @import("model.zig");

fn escape(w: *std.Io.Writer, text: m.Text) !void {
    for (text) |c| switch (c) {
        '\n' => try w.writeAll("<br>"),
        '\r' => {},
        '&' => try w.writeAll("&amp;"),
        '<' => try w.writeAll("&lt;"),
        '>' => try w.writeAll("&gt;"),
        '|', '\\', '`', '*', '_', '[', ']' => { try w.writeByte('\\'); try w.writeByte(c); },
        else => if (c < 32) try w.writeByte(' ') else try w.writeByte(c),
    };
}

pub fn json(a: m.Allocator, result: *m.Result) !m.Text { result.arena = a; return render(result, true); }
pub fn render(result: *m.Result, as_json: bool) !m.Text {
    var buffer = std.Io.Writer.Allocating.init(result.arena);
    const w = &buffer.writer;
    if (as_json) {
        try w.print("{{\"files\":{d},\"blocking\":{},\"diff\":", .{result.files, result.blocked});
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
            try std.json.Stringify.value(items, .{}, w);
            continue;
        }
        try w.print("\n## {s}\n\n", .{@tagName(section)});
        if (items.len == 0) { try w.writeAll("None.\n"); continue; }
        try w.writeAll("| Path | Line | Severity | Confidence | Reason |\n| --- | ---: | --- | --- | --- |\n");
        for (items) |item| {
            try w.writeAll("| ");
            try escape(w, item.path);
            try w.print(" | {d} | {s} | {s} | ", .{item.line, @tagName(item.severity), @tagName(item.confidence)});
            try escape(w, item.detail);
            try w.writeAll(" |\n");
        }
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
