const std = @import("std");
const parser = @import("parser.zig");
const Ast = @import("parser.zig").Ast;
const analyzer = @import("analyzer.zig");
const Emitter = @import("emit.zig").Emitter;
const VM = @import("VM.zig");

const debug = @import("build_options").debug;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;

    var argsit = try init.minimal.args.iterateAllocator(gpa);
    defer argsit.deinit();

    _ = argsit.skip();
    var files: std.ArrayList([]const u8) = .empty;
    defer files.deinit(gpa);

    var programs: std.ArrayList([]const u8) = .empty;
    defer programs.deinit(gpa);

    const arg = argsit.next() orelse return;

    const program = if (std.mem.eql(u8, "--file", arg) or std.mem.eql(u8, "-f", arg)) blk: {
        const fname = argsit.next() orelse return;
        var f = try std.Io.Dir.cwd().openFile(io, fname, .{});
        defer f.close(io);
        break :blk try std.Io.Dir.cwd().readFileAllocOptions(
            io,
            fname,
            gpa,
            .unlimited,
            .of(u8),
            0,
        );
    } else if (std.mem.eql(u8, "-e", arg)) blk: {
        break :blk try gpa.dupeSentinel(u8, argsit.next() orelse return, 0);
    } else return;
    defer gpa.free(program);

    std.process.exit(try execute(io, gpa, program));
}

fn execute(
    io: std.Io,
    gpa: std.mem.Allocator,
    source: [:0]const u8,
) !u8 {
    var ast = try Ast.parse(gpa, source, .strict);
    defer ast.deinit(gpa);

    if (ast.errors.len > 0) {
        for (ast.errors) |err| {
            std.debug.print("{}\n", .{err});
        }
        return error.ParseError;
    }

    if (debug) {
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();

        try ast.render(&out);
        std.debug.print("{s}\n", .{out.written()});
    }

    var init: u64 = undefined;
    std.Io.random(io, @ptrCast(&init));
    var xorisho = std.Random.DefaultPrng.init(init);
    var vm = VM.init(gpa, xorisho.random());
    defer vm.deinit();

    var info = try analyzer.analyze(ast, gpa);
    defer info.deinit(gpa);

    var e = Emitter.init(ast, info);
    defer e.deinit(gpa);

    try e.emit(gpa, &vm);

    var stdout: std.Io.File = .stdout();
    var stdout_buffer: [1024]u8 = undefined;
    var output = stdout.writer(io, &stdout_buffer);
    var stdin: std.Io.File = .stdin();
    var stdin_buffer: [256]u8 = undefined;
    var input = stdin.reader(io, &stdin_buffer);
    const exit_code = (try vm.execute(&output, &input.interface)) orelse 0;

    try output.flush();

    return exit_code;
}

test {
    _ = @import("VM.zig");
    _ = @import("tokenizer.zig");
    _ = @import("emit.zig");
    _ = @import("analyzer.zig");
    _ = @import("parser.zig");
}
