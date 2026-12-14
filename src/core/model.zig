const std = @import("std");
pub const Text = []const u8;
pub const Allocator = std.mem.Allocator;
pub fn eq(a: Text, b: Text) bool {
    return std.mem.eql(u8, a, b);
}
pub fn trim(s: Text) Text {
    return std.mem.trim(u8, s, " \t\r");
}
pub fn starts(s: Text, p: Text) bool {
    return std.mem.startsWith(u8, s, p);
}
pub fn oneOf(s: Text, values: []const Text) bool {
    for (values) |v| if (eq(s, v)) return true;
    return false;
}

pub const Ref = struct { value: Text, line: usize, purpose: Text = "", directory: bool = false };
pub const Refs = std.ArrayList(Ref);
pub const Page = struct {
    path: Text,
    bytes: Text,
    id: Text = "",
    status: Text = "",
    kind: Text = "",
    owner: Text = "",
    updated: Text = "",
    code_refs: std.ArrayList(Ref) = .empty,
    contract_refs: std.ArrayList(Ref) = .empty,
    supersedes: std.ArrayList(Ref) = .empty,
    replaced_by: std.ArrayList(Ref) = .empty,
    verified_by: std.ArrayList(Ref) = .empty,
    inbound: bool = false,
    indexed: bool = false,
    verified_head: bool = false,
    pub fn current(self: Page) bool {
        return starts(self.path, "active/") and eq(self.status, "active");
    }
    pub fn archived(self: Page) bool {
        return starts(self.path, "archive/") and oneOf(self.status, &.{ "archived", "deprecated" });
    }
};

pub const Section = enum {
    broken_links,
    invalid_metadata,
    stale_code_refs,
    affected_pages,
    conflicts,
    orphans,
    missing_docs,
    unverified,
    recommendations,
    pub fn action(self: Section) Text {
        return switch (self) {
            .broken_links => "Repair local links",
            .invalid_metadata => "Correct metadata, index or archive relationships before publishing",
            .stale_code_refs => "Check referenced code and re-verify the page",
            .affected_pages => "Read changed code alongside affected pages",
            .conflicts => "Resolve contradictory claims by human review before publication",
            .orphans => "Link the page from a related current page or the index",
            .missing_docs => "Document the uncovered change or review path ownership",
            .unverified => "Collect commit and test evidence; do not infer success",
            .recommendations => unreachable,
        };
    }
};
pub const Severity = enum { advisory, blocking };
pub const Confidence = enum { high, medium, low };
pub const Finding = struct {
    path: Text,
    line: usize,
    detail: Text,
    confidence: Confidence,
    severity: Severity,
    rule: ?enum { changed_reference, verification_claim } = null,
    target: ?Text = null,
    commit: ?Text = null,
    command: ?Text = null,
    evidence_matched: ?bool = null,
    pub fn lessThan(_: void, a: Finding, b: Finding) bool {
        if (!eq(a.path, b.path)) return std.mem.lessThan(u8, a.path, b.path);
        if (a.line != b.line) return a.line < b.line;
        if (!eq(a.detail, b.detail)) return std.mem.lessThan(u8, a.detail, b.detail);
        if (a.severity != b.severity) return @backingInt(a.severity) < @backingInt(b.severity);
        return @backingInt(a.confidence) < @backingInt(b.confidence);
    }
};
pub const Result = struct {
    /// Caller-owned arena for all page and finding storage.
    arena: Allocator,
    pages: std.ArrayList(Page) = .empty,
    groups: [std.enums.values(Section).len]std.ArrayList(Finding) = @splat(.empty),
    files: usize = 0,
    blocked: bool = false,
    preview: ?Text = null,
    range: ?Text = null,
    evidence: ?struct { reviewed: usize = 0, verified: usize = 0, outdated: usize = 0 } = null,
    pub fn add(self: *Result, section: Section, path: Text, line: usize, severity: Severity, confidence: Confidence, comptime fmt: Text, args: anytype) !void {
        const detail = try std.fmt.allocPrint(self.arena, fmt, args);
        const g = &self.groups[@backingInt(section)];
        if (g.items.len == 0 and section != .recommendations) try self.groups[@backingInt(Section.recommendations)].append(self.arena, .{ .path = @tagName(section), .line = 0, .severity = .advisory, .confidence = .medium, .detail = section.action() });
        try g.append(self.arena, .{ .path = path, .line = line, .detail = detail, .severity = severity, .confidence = confidence });
        if (severity == .blocking) self.blocked = true;
    }
    pub fn changedReference(self: *Result, page: Text, line: usize, target: Text) !void {
        try self.add(.stale_code_refs, page, line, .advisory, .medium, "{s} changed; check against diff head before relying on this page", .{target});
        const items_ = self.items(.stale_code_refs);
        const issue = &items_[items_.len - 1];
        issue.rule = .changed_reference;
        issue.target = target;
    }
    pub fn verificationClaim(self: *Result, path: Text, commit: Text, command: Text) !void {
        try self.add(.unverified, path, 0, .advisory, .high, "Verification trailer for {s} has no execution evidence: {s}", .{ commit, command });
        const items_ = self.items(.unverified);
        const issue = &items_[items_.len - 1];
        issue.rule = .verification_claim;
        issue.commit = commit;
        issue.command = command;
    }
    pub fn invalid(self: *Result, path: Text, line: usize, comptime fmt: Text, args: anytype) !void {
        try self.add(.invalid_metadata, path, line, .blocking, .high, fmt, args);
    }
    pub fn items(self: *Result, s: Section) []Finding {
        return self.groups[@backingInt(s)].items;
    }
};
