const std = @import("std");
const m = @import("model.zig");
const Text = m.Text;

pub const Range = struct {
    base: Text,
    head: Text,

    pub fn parse(value: Text) !Range {
        const sep = std.mem.find(u8,value,"..") orelse return error.InvalidRange;
        const base = value[0..sep];
        const head = value[sep+2..];
        if (!safeRevision(base) or !safeRevision(head)) return error.InvalidRange;
        return .{.base=base,.head=head};
    }
};

fn safeRevision(value: Text) bool {
    if (value.len == 0 or value.len > 512 or value[0] == '-' or value[0] == '.' or std.mem.find(u8,value,"..") != null) return false;
    for (value) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.findScalar(u8,"_-/.~^",c)==null) return false;
    return true;
}

pub fn hash(value: Text) bool {
    if (value.len < 4 or value.len > 64) return false;
    for (value) |c| if (!std.ascii.isHex(c)) return false;
    return true;
}

pub const Git = struct {
    io: std.Io,
    arena: m.Allocator,
    root: Text,

    fn command(self: Git, comptime n: usize, args: [n]Text, optional: bool) !?Text {
        const argv = [_]Text{"git", "--no-optional-locks", "--no-lazy-fetch", "-C", self.root} ++ args;
        const result = try std.process.run(self.arena,self.io,.{.argv=&argv,.stdout_limit=.limited(8*1024*1024),.stderr_limit=.limited(65536)});
        if (result.term != .exited or result.term.exited != 0) {
            if (optional and result.term == .exited and result.term.exited == 1) return null;
            return error.GitFailed;
        }
        if (!std.unicode.utf8ValidateSlice(result.stdout)) return error.NonUtf8;
        return result.stdout;
    }

    fn resolve(self: Git, rev: Text) !?Text {
        if (!safeRevision(rev)) return error.InvalidRevision;
        const spec = try std.fmt.allocPrint(self.arena,"{s}^{{commit}}",.{rev});
        const data = try self.command(5,.{"rev-parse","--verify","--quiet","--end-of-options",spec},true) orelse return null;
        const full = std.mem.trimEnd(u8,data,"\r\n");
        if (!hash(full)) return error.GitFailed;
        return full;
    }

    pub fn diff(self: Git, range: Range, out: *m.Result) !Diff {
        const base = try self.resolve(range.base) orelse return error.UnknownBase;
        const head = try self.resolve(range.head) orelse return error.UnknownHead;
        const fixed = try std.fmt.allocPrint(self.arena,"{s}..{s}",.{base,head});
        out.range = fixed;
        const data = (try self.command(8,.{"diff","--name-status","-z","--no-ext-diff","--no-textconv","--find-renames",fixed,"--"},false)).?;
        var result = Diff{.head=head,.range=fixed};
        var tokens = std.mem.tokenizeScalar(u8,data,0);
        while (tokens.next()) |status| {
            const path = tokens.next() orelse return error.BadGitOutput;
            try result.paths.append(self.arena,.{.status=status,.path=path});
            if (status[0] == 'R' or status[0] == 'C') {
                const new = tokens.next() orelse return error.BadGitOutput;
                try result.paths.append(self.arena,.{.status=status,.path=new});
            }
        }
        return result;
    }

    pub fn hashes(self: Git, diff_range: Diff) !Text {
        return (try self.command(5,.{"log","--no-show-signature","--format=%H",diff_range.range,"--"},false)).?;
    }

    pub fn verify(self: Git, out: *m.Result, changes: ?Diff) !void {
        var known: std.StringHashMapUnmanaged(?Text) = .empty;
        for (out.pages.items) |*p| {
            if (!m.starts(p.path,"active/")) continue;
            if (p.verified_by.items.len == 0) try out.add(.unverified,p.path,1,.advisory,.high,"no verified_by commit evidence",.{});
            for (p.verified_by.items) |item| {
                const entry = try known.getOrPut(self.arena,item.value);
                if (!entry.found_existing) entry.value_ptr.* = if (hash(item.value)) try self.resolve(item.value) else null;
                if (entry.value_ptr.*) |full| {
                    if (changes) |d| {
                        if (m.eq(full,d.head)) p.verified_head=true;
                    }
                } else try out.add(.unverified,p.path,item.line,.advisory,.high,"verified_by not a known commit: {s}",.{item.value});
            }
        }
    }
};

const Change = struct {path:Text, status:Text};
pub const Diff = struct {
    head: Text,
    range: Text,
    paths: std.ArrayList(Change) = .empty,

    pub fn contains(self: Diff, path: Text) bool {
        for (self.paths.items) |change| if (m.eq(change.path,path)) return true;
        return false;
    }

    pub fn analyze(self: Diff,out: *m.Result) !void {
        for (self.paths.items) |change| {
            var covered = false;
            for (out.pages.items) |page| {
                if (!page.current()) continue;
                for ([_]m.Refs{page.code_refs,page.contract_refs},0..) |refs,i| {
                    for (refs.items) |ref| {
                        const key = std.mem.trimEnd(u8,ref.value,"/");
                        const under = (ref.directory or ref.purpose.len != 0 or ref.value.len != key.len) and key.len != 0 and change.path.len > key.len and change.path[key.len] == '/' and m.starts(change.path,key);
                        if (!under and !m.eq(change.path,key)) continue;
                        covered=true;
                        const why = if (i == 1) "contract_refs" else if (under) "directory ownership" else "code_refs";
                        try out.add(.affected_pages,page.path,ref.line,.advisory,.high,"{s} {s} matches {s}: {s}",.{change.status,change.path,why,ref.value});
                        if (!page.verified_head) try out.add(.stale_code_refs,page.path,ref.line,.advisory,.medium,"{s} changed; check against diff head before relying on this page",.{change.path});
                        break;
                    }
                }
            }
            if (!covered and requiresDocs(change.path)) try out.add(.missing_docs,change.path,0,.blocking,.medium,"{s}: no active code_refs or contract_refs match; review public impact",.{change.status});
        }
    }
};

fn requiresDocs(path: Text) bool {
    if (m.starts(path,"wiki/") or m.starts(path,"tests/") or m.starts(path,"test/")) return false;
    if (m.starts(path,"docs/") or m.starts(path,"contracts/") or m.starts(path,"api/")) return true;
    const name = std.fs.path.basenamePosix(path);
    if (m.oneOf(name,&.{"Makefile","CMakeLists.txt","Dockerfile"})) return true;
    for ([_]Text{".zig",".zon",".c",".h",".cpp",".hpp",".rs",".sh",".bat",".ps1",".py",".js",".ts",".json",".toml",".yaml",".yml",".proto"}) |ext| if (std.ascii.endsWithIgnoreCase(name,ext)) return true;
    return false;
}
