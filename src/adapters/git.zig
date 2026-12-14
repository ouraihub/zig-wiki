const std = @import("std");
const core = @import("core");
const m = core.model;
const impact = core.impact;
const Text = m.Text;
const Diff = impact.Diff;

pub const Git = struct {
    io: std.Io,
    arena: m.Allocator,
    root: Text,

    fn command(self: Git, comptime n: usize, args: [n]Text, optional: bool) !?Text {
        const argv = [_]Text{ "git", "--no-optional-locks", "--no-lazy-fetch", "--no-replace-objects", "-C", self.root } ++ args;
        const result = try std.process.run(self.arena, self.io, .{ .argv = &argv, .stdout_limit = .limited(8 * 1024 * 1024), .stderr_limit = .limited(65536) });
        if (result.term != .exited or result.term.exited != 0) {
            if (optional and result.term == .exited and result.term.exited == 1) return null;
            @import("diagnostics").child("git", if (result.term == .exited) result.term.exited else 128, null, result.stderr);
            return error.GitFailed;
        }
        if (!std.unicode.utf8ValidateSlice(result.stdout)) return error.NonUtf8;
        return result.stdout;
    }

    pub fn resolve(self: Git, rev: Text) !?Text {
        if (!impact.safeRevision(rev)) return error.InvalidRevision;
        const spec = try std.fmt.allocPrint(self.arena, "{s}^{{commit}}", .{rev});
        const data = try self.command(5, .{ "rev-parse", "--verify", "--quiet", "--end-of-options", spec }, true) orelse return null;
        const full = std.mem.trimEnd(u8, data, "\r\n");
        if (!impact.hash(full)) return error.GitFailed;
        return full;
    }

    pub fn diff(self: Git, range: impact.Range) !Diff {
        const base = try self.resolve(range.base) orelse return error.UnknownBase;
        const head = try self.resolve(range.head) orelse return error.UnknownHead;
        return self.diffFixed(base, head, "--find-renames");
    }

    pub fn releaseDiff(self: Git, base: ?Text, head: Text) !Diff {
        for ([_]?Text{ base, head }) |maybe_rev| {
            const rev = maybe_rev orelse continue;
            if ((rev.len != 40 and rev.len != 64) or !impact.hash(rev)) return error.InvalidRevision;
            const actual = try self.resolve(rev) orelse return error.UnknownCommit;
            if (!m.eq(rev, actual)) return error.InvalidRevision;
        }
        if (base) |b| {
            if (try self.command(4, .{ "merge-base", "--is-ancestor", b, head }, true) == null) return error.UnrelatedBase;
        }
        return self.diffFixed(base, head, "--no-renames");
    }

    pub fn latest(self: Git, working_tree: bool) !Diff {
        const head = try self.resolve("HEAD") orelse return error.NoCommits;
        if (working_tree) {
            var result = Diff{ .head = head, .range = try std.fmt.allocPrint(self.arena, "{s}..WORKTREE", .{head}) };
            const files = (try self.command(10, .{ "diff", "--name-status", "-z", "--no-ext-diff", "--no-textconv", "--no-renames", "--no-relative", "--ignore-submodules=none", head, "--" }, false)).?;
            try self.parseChanges(&result, files);
            const extra = (try self.command(5, .{ "ls-files", "--others", "--exclude-standard", "--full-name", "-z" }, false)).?;
            var it = std.mem.tokenizeScalar(u8, extra, 0);
            while (it.next()) |path| try result.paths.append(self.arena, .{ .status = "?", .path = path });
            return result;
        }
        const parent = try self.resolve(try std.fmt.allocPrint(self.arena, "{s}^1", .{head}));
        if (parent == null) {
            const shallow = (try self.command(2, .{ "rev-parse", "--is-shallow-repository" }, false)).?;
            if (!m.eq(m.trim(std.mem.trimEnd(u8, shallow, "\n")), "false")) return error.IncompleteHistory;
        }
        return self.diffFixed(parent, head, "--find-renames");
    }

    fn diffFixed(self: Git, base: ?Text, head: Text, renames: Text) !Diff {
        const fixed = if (base) |b| try std.fmt.allocPrint(self.arena, "{s}..{s}", .{ b, head }) else head;
        var result = Diff{ .head = head, .range = fixed };
        if (base == null) {
            const tree = (try self.command(6, .{ "ls-tree", "--full-tree", "-r", "--name-only", "-z", head }, false)).?;
            var paths = std.mem.tokenizeScalar(u8, tree, 0);
            while (paths.next()) |path| try result.paths.append(self.arena, .{ .status = "A", .path = path });
            return result;
        }
        const data = (try self.command(10, .{ "diff", "--name-status", "-z", "--no-ext-diff", "--no-textconv", renames, "--no-relative", "--ignore-submodules=none", fixed, "--" }, false)).?;
        try self.parseChanges(&result, data);
        return result;
    }

    fn parseChanges(self: Git, result: *Diff, data: Text) !void {
        var tokens = std.mem.tokenizeScalar(u8, data, 0);
        while (tokens.next()) |status| {
            const path = tokens.next() orelse return error.BadGitOutput;
            try result.paths.append(self.arena, .{ .status = status, .path = path });
            if (status[0] == 'R' or status[0] == 'C') {
                const new = tokens.next() orelse return error.BadGitOutput;
                try result.paths.append(self.arena, .{ .status = status, .path = new });
            }
        }
    }

    pub fn hashes(self: Git, diff_range: Diff) !std.mem.TokenIterator(u8, .any) {
        const data = (try self.command(6, .{ "log", "--no-show-signature", "--no-merges", "--format=%H", diff_range.range, "--" }, false)).?;
        return std.mem.tokenizeAny(u8, data, "\r\n");
    }

    pub fn updatesActive(self: Git, commit: Text) !bool {
        const names = (try self.command(12, .{ "diff-tree", "--root", "--no-commit-id", "-r", "--no-renames", "--name-only", "-z", "--no-relative", "--diff-filter=AM", commit, "--", "wiki/active/" }, false)).?;
        var paths = std.mem.tokenizeScalar(u8, names, 0);
        while (paths.next()) |name| if (std.mem.endsWith(u8, name, ".md")) return true;
        return false;
    }

    pub fn trailers(self: Git, commit: Text) !?Trailers {
        const data = (try self.command(11, .{ "-c", "trailer.separators=:", "-c", "trailer.change-class.key=Change-Class", "log", "-1", "--no-show-signature", "--no-notes", "--format=%(trailers:only,unfold)%x00%B", commit, "--" }, false)).?;
        const sep = std.mem.findScalar(u8, data, 0) orelse return null;
        return .{ .lines = std.mem.tokenizeScalar(u8, data[0..sep], '\n'), .message = data[sep + 1 ..] };
    }
};

pub const Trailers = struct {
    lines: std.mem.TokenIterator(u8, .scalar),
    message: Text,

    pub fn next(self: *Trailers) ?struct { key: Text, value: Text } {
        while (self.lines.next()) |line| {
            const colon = std.mem.findScalar(u8, line, ':') orelse continue;
            return .{ .key = m.trim(line[0..colon]), .value = m.trim(line[colon + 1 ..]) };
        }
        return null;
    }

    pub fn breakingSubject(self: Trailers) bool {
        const subject = self.message[0 .. std.mem.findScalar(u8, self.message, '\n') orelse self.message.len];
        const marker = std.mem.findScalar(u8, subject, ':') orelse 0;
        return marker != 0 and subject[marker - 1] == '!';
    }

    // Git does not normally recognize the space in BREAKING CHANGE. Look only in
    // the final trailer paragraph, after the subject, and unfold continuation lines.
    pub fn breakingTrailers(self: Trailers, arena: m.Allocator, out: *std.ArrayList(Text)) !void {
        const message = std.mem.trimEnd(u8, self.message, " \t\r\n");
        var lines = std.mem.splitScalar(u8, message, '\n');
        _ = lines.first();
        var start: ?usize = null;
        while (lines.next()) |line| {
            if (m.trim(line).len == 0) start = lines.index;
        }
        const trailer_start = start orelse return;
        lines = std.mem.splitScalar(u8, message[trailer_start..], '\n');
        while (lines.next()) |line| {
            const prefix = "BREAKING CHANGE:";
            if (!m.starts(line, prefix)) continue;
            var value = m.trim(line[prefix.len..]);
            var unfolded: std.ArrayList(u8) = .empty;
            while (lines.peek()) |continuation_line| {
                if (continuation_line.len == 0 or (continuation_line[0] != ' ' and continuation_line[0] != '\t')) break;
                _ = lines.next();
                const continuation = m.trim(continuation_line);
                if (continuation.len == 0) continue;
                if (value.len == 0) {
                    value = continuation;
                    continue;
                }
                if (unfolded.items.len == 0) try unfolded.appendSlice(arena, value);
                try unfolded.append(arena, ' ');
                try unfolded.appendSlice(arena, continuation);
            }
            try out.append(arena, if (unfolded.items.len == 0) value else unfolded.items);
        }
    }
};
