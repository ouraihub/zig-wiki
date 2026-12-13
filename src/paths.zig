const std = @import("std");
const m = @import("model.zig");
const Text = m.Text;
const Dir = std.Io.Dir;
const Io = std.Io;
const windows = @import("builtin").os.tag == .windows;
const separators = if (windows) "/\\" else "/";

fn component(name: Text) bool {
    if (name.len == 0 or m.eq(name, ".") or m.eq(name, "..") or std.ascii.eqlIgnoreCase(name, ".git")) return false;
    if (std.mem.findAny(u8, name, ":/\\\x00") != null) return false;
    if (name[name.len-1] == ' ' or name[name.len-1] == '.') return false;
    const stem = name[0..std.mem.findScalar(u8, name, '.') orelse name.len];
    for ([_]Text{"con", "aux", "prn", "nul", "conin$", "conout$"}) |reserved| if (std.ascii.eqlIgnoreCase(stem, reserved)) return false;
    if (stem.len == 4 and (std.ascii.startsWithIgnoreCase(stem, "com") or std.ascii.startsWithIgnoreCase(stem, "lpt")) and std.ascii.isDigit(stem[3])) return false;
    return true;
}

pub fn relative(path: Text) bool {
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |name| if (!component(name)) return false;
    return true;
}

pub fn child(io: Io, parent: Dir, name: Text) !Dir {
    if (!component(name) or (try parent.statFile(io, name, .{.follow_symlinks=false})).kind != .directory) return error.UnsafeDirectory;
    return parent.openDir(io, name, .{.iterate=true, .follow_symlinks=false});
}

/// User-supplied CLI paths may start at a drive root; never follow a link
/// between that anchor (or cwd) and the selected directory.
pub fn open(io: Io, path: Text, exclude: ?Dir) !Dir {
    const drive = std.fs.path.diskDesignator(path);
    const absolute = std.fs.path.isAbsolute(path);
    if (windows and ((drive.len != 0 and !absolute) or (absolute and drive.len != 2))) return error.UnsafeDirectory;
    var dir = try Dir.cwd().openDir(io, if (absolute) path[0..drive.len+1] else ".", .{.iterate=true});
    errdefer dir.close(io);
    var parts = std.mem.tokenizeAny(u8, path[drive.len..], separators);
    while (parts.next()) |name| {
        if (m.eq(name, ".")) continue;
        const next = try child(io, dir, name);
        dir.close(io);
        dir = next;
    }
    if (exclude) |wiki| {
        const protected = try wiki.realPathFileAlloc(io, ".", std.heap.page_allocator);
        defer std.heap.page_allocator.free(protected);
        const dest = try dir.realPathFileAlloc(io, ".", std.heap.page_allocator);
        defer std.heap.page_allocator.free(dest);
        if (std.ascii.startsWithIgnoreCase(dest, protected) and (dest.len == protected.len or std.mem.findScalar(u8, separators, dest[protected.len]) != null)) return error.ProtectedWiki;
    }
    return dir;
}

pub fn kind(io: Io, root: Dir, path: Text) !?Io.File.Kind {
    if (!relative(path)) return null;
    var parts = std.mem.splitScalar(u8, path, '/');
    var dir = root;
    var owned = false;
    defer if (owned) dir.close(io);
    while (parts.next()) |name| {
        const stat = dir.statFile(io, name, .{.follow_symlinks=false}) catch |err| switch (err) {
            error.FileNotFound, error.NotDir => return null,
            else => return err,
        };
        if (stat.kind != .file and stat.kind != .directory) return null;
        if (parts.peek() == null) return stat.kind;
        if (stat.kind != .directory) return null;
        const next = try dir.openDir(io, name, .{.follow_symlinks=false});
        if (owned) dir.close(io);
        owned = true;
        dir = next;
    }
    return null;
}

pub fn read(arena: m.Allocator, io: Io, parent: Dir, name: Text) !Text {
    if (!component(name) or try kind(io, parent, name) != .file) return error.UnsafeFile;
    const file = try parent.openFile(io, name, .{.follow_symlinks=false});
    defer file.close(io);
    var buf: [4096]u8 = undefined;
    var reader = file.reader(io, &buf);
    const bytes = try reader.interface.allocRemaining(arena, .limited(4*1024*1024));
    if (!std.unicode.utf8ValidateSlice(bytes)) return error.NonUtf8;
    return if (m.starts(bytes, "\xef\xbb\xbf")) bytes[3..] else bytes;
}

pub fn readPlan(arena: m.Allocator, io: Io, path: Text) !Text {
    const dir = try open(io, std.fs.path.dirname(path) orelse ".", null);
    defer dir.close(io);
    return read(arena, io, dir, std.fs.path.basename(path));
}

pub fn output(io: Io, wiki: Dir, path: Text, data: Text) !void {
    const name = std.fs.path.basename(path);
    if (!component(name) or (!std.ascii.endsWithIgnoreCase(name,".md") and !std.ascii.endsWithIgnoreCase(name,".json"))) return error.UnsafeOutput;
    const dir = try open(io, std.fs.path.dirname(path) orelse ".", wiki);
    defer dir.close(io);
    const file = try dir.createFile(io, name, .{.exclusive=true});
    defer file.close(io);
    try file.writeStreamingAll(io, data);
}
