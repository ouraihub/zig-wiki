const std = @import("std");
const m = @import("model.zig");
const meta = @import("metadata.zig");
const paths = @import("paths.zig");

fn safe(path: []const u8) bool { return paths.relative(path); }
fn join(a: m.Allocator, base: []const u8, target: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a);
    if (target.len == 0 or target[0] == '#') return try a.dupe(u8, target);
    if (target[0] == '/') return try a.dupe(u8, target);
    try out.appendSlice(a, base);
    if (out.items.len != 0) try out.append(a, '/');
    var it = std.mem.splitScalar(u8,target,'/');
    while (it.next()) |part| {
        if (part.len == 0 or m.eq(part,".")) continue;
        if (m.eq(part,"..")) { if (out.items.len == 0) return try a.dupe(u8,"../"); const slash = std.mem.lastIndexOfScalar(u8,out.items,'/') orelse return try a.dupe(u8,"../"); out.shrinkRetainingCapacity(slash); continue; }
        if (out.items.len != 0) try out.append(a,'/');
        try out.appendSlice(a,part);
    }
    return out.toOwnedSlice(a);
}
fn exists(io: std.Io, root: std.Io.Dir, path: []const u8) bool {
    if (!safe(path)) return false;
    return paths.kind(io,root,path) catch null != null;
}
fn addLink(a: m.Allocator, io: std.Io, root: std.Io.Dir, page: []const u8, line: usize, raw: []const u8, out: *m.Result) !void {
    var target = raw;
    if (std.mem.indexOfScalar(u8,target,'#')) |i| target=target[0..i];
    if (std.mem.indexOfScalar(u8,target,'?')) |i| target=target[0..i];
    if (target.len == 0 or std.ascii.startsWithIgnoreCase(target,"http://") or std.ascii.startsWithIgnoreCase(target,"https://") or std.mem.startsWith(u8,target,"mailto:")) return;
    const dir = std.fs.path.dirname(page) orelse "";
    const resolved = try join(a,dir,target);
    defer a.free(resolved);
    if (!exists(io,root,resolved)) try out.add(.broken_links,page,line,.blocking,.high,"missing local link: {s}",.{raw});
}
fn links(a: m.Allocator, io: std.Io, root: std.Io.Dir, path: []const u8, bytes: []const u8, out: *m.Result) !void {
    var lines=std.mem.splitScalar(u8,bytes,'\n'); var no:usize=0;
    while (lines.next()) |line| : (no+=1) {
        var pos:usize=0;
        while (std.mem.indexOfPos(u8,line,pos,"](")) |open| {
            const start=open+2; const end=std.mem.indexOfScalarPos(u8,line,start,')') orelse break;
            try addLink(a,io,root,path,no+1,m.trim(line[start..end]),out); pos=end+1;
        }
    }
}
fn collect(a: m.Allocator, io: std.Io, dir: std.Io.Dir, prefix: []const u8, out: *m.Result) !void {
    var it=dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.name.len==0 or m.eq(entry.name,".git")) continue;
        const path=if(prefix.len==0) try a.dupe(u8,entry.name) else try std.fmt.allocPrint(a,"{s}/{s}",.{prefix,entry.name});
        defer a.free(path);
        if (entry.kind == .directory) { var child=paths.child(io,dir,entry.name) catch continue; defer child.close(io); try collect(a,io,child,path,out); continue; }
        if (entry.kind != .file or !std.ascii.endsWithIgnoreCase(entry.name,".md")) continue;
        const bytes=paths.read(a,io,dir,entry.name) catch |err| { try out.add(.invalid_metadata,path,0,.blocking,.high,"cannot read page: {s}",.{@errorName(err)}); continue; };
        out.files += 1;
        var page=m.Page{.path=try a.dupe(u8,path)};
        _ = meta.parse(out,&page,bytes) catch |err| { try out.add(.invalid_metadata,page.path,0,.blocking,.high,"metadata parser failed: {s}",.{@errorName(err)}); 0; };
        try out.pages.append(a,page);
        try links(a,io,dir,path,bytes,out);
    }
}
fn refs(io: std.Io, wiki_root: std.Io.Dir, repo_root: std.Io.Dir, out: *m.Result) !void {
    for (out.pages.items) |*p| {
        for ([_]m.Refs{p.code_refs,p.contract_refs},0..) |items,idx| for (items.items) |r| {
            const k=std.mem.trimEnd(u8,r.value,"/");
            if (!exists(io, repo_root, k)) try out.add(.stale_code_refs,p.path,r.line,.blocking,.high,"missing {s}: {s}",.{if(idx==0) "code_ref" else "contract_ref",r.value});
        };
    }
    for (out.pages.items) |*p| {
        if (p.current() and !p.indexed) try out.add(.orphans,p.path,1,.blocking,.medium,"active page is not listed by index.md",.{});
        if (!p.current()) continue;
        for (p.supersedes.items) |s| {
            var found = false;
            for (out.pages.items) |q| {
                if (!m.eq(q.id, s.value)) continue;
                found = true;
                if (q.replaced_by.items.len == 0) try out.add(.invalid_metadata, p.path, s.line, .blocking, .high, "supersedes {s} without archive replaced_by", .{s.value});
            }
            if (!found) try out.add(.invalid_metadata, p.path, s.line, .blocking, .high, "unknown superseded page: {s}", .{s.value});
        }
    }
}
fn index(out: *m.Result, bytes: []const u8, path: []const u8) !void {
    var lines=std.mem.splitScalar(u8,bytes,'\n'); var no:usize=0;
    while (lines.next()) |line| : (no += 1) {
        var pos: usize = 0;
        while (std.mem.indexOfPos(u8, line, pos, "](")) |open| {
            const s = open + 2;
            const e = std.mem.indexOfScalarPos(u8, line, s, ')') orelse break;
            const t = m.trim(line[s..e]);
            if (std.mem.endsWith(u8, t, ".md")) for (out.pages.items) |*p| if (m.eq(p.path, t)) {
                if (p.indexed) try out.add(.invalid_metadata, path, no + 1, .blocking, .high, "duplicate index entry: {s}", .{t});
                p.indexed = true; p.inbound = true;
            };
            pos = e + 1;
        }
    }
}
pub fn scan(a: m.Allocator, io: std.Io, root: std.Io.Dir, out: *m.Result) !void {
    out.arena=a; try collect(a,io,root,"",out);
    var index_bytes: ?[]const u8=null; for(out.pages.items)|p|if(m.eq(p.path,"index.md")) { index_bytes=paths.read(a,io,root,"index.md") catch null; break; };
    if(index_bytes)|bytes|try index(out,bytes,"index.md");
    try refs(io, root, root, out);
}
pub fn scanWithRepo(a: m.Allocator, io: std.Io, wiki_root: std.Io.Dir, repo_root: std.Io.Dir, out: *m.Result) !void {
    out.arena = a;
    try collect(a, io, wiki_root, "", out);
    var index_bytes: ?[]const u8 = null;
    for (out.pages.items) |p| if (m.eq(p.path, "index.md")) { index_bytes = paths.read(a, io, wiki_root, "index.md") catch null; break; };
    if (index_bytes) |bytes| try index(out, bytes, "index.md");
    try refs(io, wiki_root, repo_root, out);
}
pub fn scanFile(a:m.Allocator,io:std.Io,root:std.Io.Dir,path:[]const u8,out:*m.Result)!void { const bytes=paths.read(a,io,root,path) catch return; out.files+=1; try links(a,io,root,path,bytes,out); }
