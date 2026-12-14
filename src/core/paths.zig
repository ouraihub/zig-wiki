const std = @import("std");
const m = @import("model.zig");
const Text = m.Text;

pub fn component(name: Text) bool {
    if (name.len == 0 or m.eq(name, ".") or m.eq(name, "..") or std.ascii.eqlIgnoreCase(name, ".git")) return false;
    if (std.mem.findAny(u8, name, ":/\\\x00") != null) return false;
    if (name[name.len - 1] == ' ' or name[name.len - 1] == '.') return false;
    const stem = name[0 .. std.mem.findScalar(u8, name, '.') orelse name.len];
    for ([_]Text{ "con", "aux", "prn", "nul", "conin$", "conout$" }) |reserved| if (std.ascii.eqlIgnoreCase(stem, reserved)) return false;
    if (stem.len == 4 and (std.ascii.startsWithIgnoreCase(stem, "com") or std.ascii.startsWithIgnoreCase(stem, "lpt")) and std.ascii.isDigit(stem[3])) return false;
    return true;
}

pub fn relative(path: Text) bool {
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |name| if (!component(name)) return false;
    return true;
}
