const std = @import("std");
const wiki = @import("zig_wiki");
fn usage(w: *std.Io.Writer) !void { try w.writeAll("usage: zig-wiki <check|impact|report> [--root wiki] [--diff base..head] [--format markdown|json] [--output path] [--release-plan path]\n"); }
fn bad(init: std.process.Init) !void { var b:[256]u8=undefined;var w=std.Io.File.stderr().writer(init.io,&b);try usage(&w.interface);std.process.exit(2); }
fn finding(result:*wiki.model.Result,path:[]const u8,detail:[]const u8)!void { try result.add(.unverified,path,0,.blocking,.high,"{s}",.{detail}); }
fn plan(init: std.process.Init,a:std.mem.Allocator,path:[]const u8,result:*wiki.model.Result)!void {
    const bytes=wiki.paths.readPlan(a,init.io,path) catch {try finding(result,path,"release plan cannot be read");return;};
    var parsed=std.json.parseFromSlice(std.json.Value,a,bytes,.{}) catch {try finding(result,path,"release plan is invalid JSON");return;}; defer parsed.deinit();
    if(parsed.value != .object){try finding(result,path,"release plan root is not an object");return;}
    for([_][]const u8{"schema","repository","base_ref","code_head","changed_paths","commits"})|field|if(parsed.value.object.get(field)==null)try finding(result,path,std.fmt.allocPrint(a,"release plan missing trusted field: {s}",.{field}) catch "release plan missing trusted field");
    if(parsed.value.object.get("changelog_preview"))|v|if(v==.string)result.preview=v.string;
    if(parsed.value.object.get("changed_paths"))|v|if(v==.array)for(v.array.items)|p|if(p==.string) { const clean=wiki.model.trim(p.string); if(clean.len==0 or !wiki.paths.relative(clean)) try finding(result,path,"release plan contains unsafe changed path"); }
    if(parsed.value.object.get("commits"))|v|if(v==.array)for(v.array.items)|c|{if(c != .object){try finding(result,path,"release plan commit is not an object");continue;} if(c.object.get("hash") == null or c.object.get("trailers") == null) try finding(result,path,"release plan commit missing trusted hash or trailers"); if(c.object.get("complete"))|done|if(done==.bool and !done.bool) try finding(result,path,"release plan commit is incomplete");};
}
pub fn main(init: std.process.Init) !void {
    var args=try std.process.Args.Iterator.initAllocator(init.minimal.args,init.gpa);defer args.deinit();_=args.next();const command=args.next()orelse return bad(init); var root_path:[]const u8=".";var diff: ?[]const u8=null;var output: ?[]const u8=null;var format:[]const u8="markdown";var release: ?[]const u8=null;
    while(args.next())|arg|{if(std.mem.eql(u8,arg,"--root")){root_path=args.next()orelse return bad(init);}else if(std.mem.eql(u8,arg,"--diff")){diff=args.next()orelse return bad(init);}else if(std.mem.eql(u8,arg,"--format")){format=args.next()orelse return bad(init);}else if(std.mem.eql(u8,arg,"--output")){output=args.next()orelse return bad(init);}else if(std.mem.eql(u8,arg,"--release-plan")){release=args.next()orelse return bad(init);}else if(std.mem.startsWith(u8,arg,"--release-plan=")){release=arg[15..];}else return bad(init);}
    if(!wiki.model.oneOf(command,&.{"check","impact","report"}) or !wiki.model.oneOf(format,&.{"markdown","json"})) return bad(init);
    var root=wiki.paths.open(init.io,root_path,null) catch {var b:[128]u8=undefined;var w=std.Io.File.stderr().writer(init.io,&b);try w.interface.writeAll("cannot open wiki root\n");std.process.exit(2);};defer root.close(init.io);
    var result=wiki.model.Result{.arena=init.gpa};defer result.deinit();try wiki.scan.scan(init.gpa,init.io,root,&result);
    if(release)|p|try plan(init,init.gpa,p,&result);
    if(diff)|d|{const range=wiki.impact.Range.parse(d) catch {try finding(&result,d,"invalid diff range");null;}; if(range)|r|{var git=wiki.impact.Git{.io=init.io,.arena=init.gpa,.root=root_path};const changes=git.diff(r,&result) catch {try finding(&result,d,"git diff cannot be read");null;};if(changes)|c|{try git.verify(&result,c);try c.analyze(&result);}}}
    const rendered=try wiki.report.render(&result,std.mem.eql(u8,format,"json"));defer init.gpa.free(rendered);
    if(output)|p|wiki.paths.output(init.io,root,p,rendered) catch {try finding(&result,p,"report output cannot be written");}; else try std.Io.File.stdout().writeStreamingAll(init.io,rendered);
    if(result.blocked)std.process.exit(1);
}
