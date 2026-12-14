const std = @import("std");
const core = @import("core");
const m = core.model;
const component = core.paths.component;
pub const relative = core.paths.relative;
const Text = m.Text;
const Dir = std.Io.Dir;
const Io = std.Io;
const windows = @import("builtin").os.tag == .windows;
const separators = if (windows) "/\\" else "/";

pub fn child(io: Io, parent: Dir, name: Text) !Dir {
    if (!component(name) or (try parent.statFile(io, name, .{ .follow_symlinks = false })).kind != .directory) return error.UnsafeDirectory;
    return parent.openDir(io, name, .{ .iterate = true, .follow_symlinks = false });
}

/// User-supplied CLI paths may start at a drive root; never follow a link
/// between that anchor (or cwd) and the selected directory.
pub fn open(io: Io, path: Text, exclude: ?Dir) !Dir {
    const drive = std.fs.path.diskDesignator(path);
    const absolute = std.fs.path.isAbsolute(path);
    if (windows and ((drive.len != 0 and !absolute) or (absolute and drive.len != 2))) return error.UnsafeDirectory;
    var dir = try Dir.cwd().openDir(io, if (absolute) path[0 .. drive.len + 1] else ".", .{ .iterate = true });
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

/// A project can be selected directly, through its conventional wiki/ child,
/// or as a standalone Wiki with its own index or active directory.
pub const Roots = struct {
    wiki: Dir,
    repo: Dir,
    repo_path: Text,
    nested: bool,

    pub fn openSelected(a: m.Allocator, io: Io, path: Text) !Roots {
        const selected = try open(io, path, null);
        errdefer selected.close(io);
        const real = try selected.realPathFileAlloc(io, ".", a);
        const name = std.fs.path.basename(real);
        if (if (windows) std.ascii.eqlIgnoreCase(name, "wiki") else m.eq(name, "wiki")) {
            const parent = std.fs.path.dirname(real) orelse return error.UnsafeDirectory;
            return .{ .wiki = selected, .repo = try open(io, parent, null), .repo_path = parent, .nested = true };
        }
        if (selected.statFile(io, "wiki", .{ .follow_symlinks = false })) |_| {
            return .{ .wiki = try child(io, selected, "wiki"), .repo = selected, .repo_path = real, .nested = true };
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => return err,
        }
        if (try kind(io, selected, "index.md") != .file and try kind(io, selected, "active") != .directory)
            return error.MissingWiki;
        return .{ .wiki = selected, .repo = selected, .repo_path = real, .nested = false };
    }

    pub fn close(self: Roots, io: Io) void {
        self.wiki.close(io);
        if (self.nested) self.repo.close(io);
    }
};

pub fn kind(io: Io, root: Dir, path: Text) !?Io.File.Kind {
    if (!relative(path)) return null;
    var parts = std.mem.splitScalar(u8, path, '/');
    var dir = root;
    var owned = false;
    defer if (owned) dir.close(io);
    while (parts.next()) |name| {
        const stat = dir.statFile(io, name, .{ .follow_symlinks = false }) catch |err| switch (err) {
            error.FileNotFound, error.NotDir => return null,
            else => return err,
        };
        if (stat.kind != .file and stat.kind != .directory) return null;
        if (parts.peek() == null) return stat.kind;
        if (stat.kind != .directory) return null;
        const next = try dir.openDir(io, name, .{ .follow_symlinks = false });
        if (owned) dir.close(io);
        owned = true;
        dir = next;
    }
    return null;
}

pub fn read(arena: m.Allocator, io: Io, parent: Dir, name: Text) !Text {
    if (!component(name) or try kind(io, parent, name) != .file) return error.UnsafeFile;
    const file = try parent.openFile(io, name, .{ .follow_symlinks = false });
    defer file.close(io);
    var buf: [4096]u8 = undefined;
    var reader = file.reader(io, &buf);
    const bytes = try reader.interface.allocRemaining(arena, .limited(4 * 1024 * 1024));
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
    if (!component(name) or (!std.ascii.endsWithIgnoreCase(name, ".md") and !std.ascii.endsWithIgnoreCase(name, ".json"))) return error.UnsafeOutput;
    const dir = try open(io, std.fs.path.dirname(path) orelse ".", wiki);
    defer dir.close(io);
    const file = try dir.createFile(io, name, .{ .exclusive = true });
    defer file.close(io);
    try file.writeStreamingAll(io, data);
}
