const std = @import("std");
const ansi = @import("ansi.zig");
const ring_buffer = @import("ring_buffer.zig");

fn linearInterpolation(comptime Int: type, value: Int, in_min: Int, in_max: Int, out_min: Int, out_max: Int) Int {
    return (value - in_min) * (out_max - out_min) / (in_max - in_min) + out_min;
}

pub fn getTerminalSize() ?struct { u16, u16 } {
    const TIOCGWINSZ = 0x5413;

    const builtin = @import("builtin");

    const SYS_IOCTL = switch (builtin.cpu.arch) {
        .x86_64 => std.os.linux.syscalls.X64.ioctl,
        .aarch64 => std.os.linux.syscalls.Arm64.ioctl,
        else => |arch| {
            @compileError(std.fmt.comptimePrint("architecture '{}' is not supported!", .{arch}));
        },
    };

    const Winsize = extern struct {
        ws_row: u16,
        ws_col: u16,
        ws_xpixel: u16,
        ws_ypixel: u16,
    };

    var ws: Winsize = undefined;
    const fd: usize = 1;
    const ret = std.os.linux.syscall3(
        SYS_IOCTL,
        fd,
        TIOCGWINSZ,
        @intFromPtr(&ws),
    );
    if (ret != 0) {
        const errno = -@as(*i64, @ptrFromInt(@intFromPtr(&ret))).*;
        _ = errno;
        return null;
    }
    const width = ws.ws_col;
    const height = ws.ws_row;
    return .{ width, height };
}

fn getRandomChar(rand: std.Random) u21 {
    const table = @import("unicodes.zig").unicode_look_up_table;
    return table[rand.intRangeLessThan(usize, 0, table.len)];
}

const ErrnoError = error{Errno};
/// use std.os.linux.SIG for an enum of signals
/// if errno_return_ptr is provided, the errno will be assigned to pointee in case of error
pub fn registerSignalHandler(signal: u8, handler: std.os.linux.Sigaction.handler_fn, errno_return_ptr: ?*std.os.linux.E) !void {
    const sigaction = std.os.linux.Sigaction{
        .handler = .{ .handler = handler },
        .flags = 0,
        .mask = [1]c_ulong{0},
    };

    const return_value = std.os.linux.sigaction(signal, &sigaction, null);
    if (return_value != 0) {
        if (errno_return_ptr != null) errno_return_ptr.?.* = @enumFromInt(return_value);
        return ErrnoError.Errno;
    }
}

const AtomicBool = std.atomic.Value(bool);
var continue_loop = AtomicBool.init(true);
fn setContinueLoop(new_value: bool) void {
    continue_loop.store(new_value, .release);
}
fn shouldContinueLoop() bool {
    return continue_loop.load(.acquire);
}

pub fn sigIntHandler(sig_int: i32) callconv(.c) void {
    _ = sig_int;
    setContinueLoop(false);
}

pub fn registerSigHandlers() !void {
    try registerSignalHandler(std.os.linux.SIG.INT, sigIntHandler, null);
}

fn initLines(lines: []Line, rand: std.Random, width: u16, height: u16) void {
    for (lines) |*line| {
        const x = rand.intRangeLessThan(u16, 1, width);
        const y = rand.intRangeLessThan(i32, -@as(i32, @intCast(height)), height);
        line.* = Line{ .top_char_pos = .{ x, y } };
        for (0..line_max_length) |_| line.buffer.add(getRandomChar(rand));
    }
}

fn draw(lines: []Line, rand: std.Random, width: u16, height: u16, stdout: *std.Io.Writer) !void {
    try stdout.print(ansi.bg_reset_seq, .{});
    try stdout.print(ansi.bg_rgb_seq, Color.black.asRgbTuple());
    try stdout.print(ansi.clear_display, .{});

    for (lines) |*line| {
        line.next(getRandomChar(rand));
        const replace_percent_chance = 25;
        if (rand.intRangeLessThan(u8, 0, 100) < replace_percent_chance) {
            const index = rand.int(u8) % line.buffer.len;
            const char = getRandomChar(rand);
            line.buffer.set(index, char).?;
        }

        const must_reset = try line.drawLine(height, stdout);
        if (must_reset) line.reset(rand.intRangeLessThan(u16, 1, width), -line_max_length - rand.intRangeLessThan(i32, 0, line_max_length / 4), rand);
    }
    try stdout.flush();
}

const Args = struct {
    seed: ?[:0]const u8 = null,
};

fn printHelp(program_name: [:0]const u8) void {
    const stderr_buffer_size = 1024;
    var stderr_buffer: [stderr_buffer_size]u8 = undefined;
    var stderr_writer = std.fs.File.stdout().writer(&stderr_buffer);
    const stderr = &stderr_writer.interface;

    const help_text =
        \\{s} usage:
        \\  --seed <string> string from which seed will be built (optional).
        \\
        \\
    ;
    stderr.print(help_text, .{program_name}) catch unreachable;
    stderr.flush() catch unreachable;
}

fn parseArgs() Args {
    var args_iter = std.process.args();
    var args = Args{};
    const program_name = args_iter.next().?;

    var seed_pos: ?usize = null;
    var loop_count: usize = 0;
    while (args_iter.next()) |arg| {
        const i = loop_count;
        loop_count += 1;

        if (std.mem.eql(u8, arg, "--seed")) {
            seed_pos = i;
            continue;
        }

        if (seed_pos != null and i == seed_pos.? + 1) args.seed = arg;
    }

    if (seed_pos != null and args.seed == null) {
        // --seed has been specified but argument to it hasn't
        printHelp(program_name);
        std.process.exit(1);
    }

    return args;
}

pub fn main() !u8 {
    const args = parseArgs();

    registerSigHandlers() catch {
        std.debug.print("Failed to register signal handler\n", .{});
        return 1;
    };

    const width, const height = getTerminalSize() orelse {
        std.debug.print("Failed to get terminal size\n", .{});
        return 1;
    };

    var seed: u64 = undefined;
    if (args.seed) |seed_str| {
        for (seed_str) |byte| {
            seed += byte;
        }
    } else {
        try std.posix.getrandom(std.mem.asBytes(&seed));
    }

    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();

    const stdout_buffer_size = 32384 * 8;
    var stdout_buffer: [stdout_buffer_size]u8 = undefined;
    var stdout_writer = std.fs.File.stdout().writer(&stdout_buffer);
    const stdout = &stdout_writer.interface;

    // flushing the exit ansi codes
    defer stdout.flush() catch unreachable;

    try stdout.print(ansi.enter_alt_buffer_seq, .{});
    defer stdout.print(ansi.exit_alt_buffer_seq, .{}) catch unreachable;

    try stdout.print(ansi.hide_cursor, .{});
    defer stdout.print(ansi.show_cursor, .{}) catch unreachable;

    try stdout.flush();

    const line_count = 100;
    var lines: [line_count]Line = undefined;

    initLines(&lines, rand, width, height);

    const frame_delta_target_ns = 125 * std.time.ns_per_ms;

    var last_draw_timestamp_ns = std.time.nanoTimestamp();

    while (shouldContinueLoop()) {
        try draw(&lines, rand, width, height, stdout);

        const now_timestamp_ns = std.time.nanoTimestamp();
        const diff = now_timestamp_ns - last_draw_timestamp_ns;
        last_draw_timestamp_ns = now_timestamp_ns;
        const time_to_sleep_ns = frame_delta_target_ns - diff;
        // if diff is higher than target then don't sleep
        if (time_to_sleep_ns > 0) std.Thread.sleep(@intCast(time_to_sleep_ns));
    }

    return 0;
}

const Color = struct {
    data: u32,

    const Self = @This();
    pub fn asRgbTuple(self: Self) struct { u8, u8, u8 } {
        return .{
            @intCast(self.data >> 24),
            @intCast((self.data >> 16) & 0xFF),
            @intCast((self.data >> 8) & 0xFF),
        };
    }

    pub fn asRgbaTuple(self: Self) struct { u8, u8, u8, u8 } {
        return .{
            @intCast(self.data >> 24),
            @intCast((self.data >> 16) & 0xFF),
            @intCast((self.data >> 8) & 0xFF),
            @intCast((self.data >> 0) & 0xFF),
        };
    }

    pub fn setR(self: *Self, r: u8) *Self {
        self.data = (self.data & 0x00_FF_FF_FF) | (@as(u32, r) << 24);
        return self;
    }
    pub fn setG(self: *Self, g: u8) *Self {
        self.data = (self.data & 0xFF_00_FF_FF) | (@as(u32, g) << 16);
        return self;
    }
    pub fn setB(self: *Self, b: u8) *Self {
        self.data = (self.data & 0xFF_FF_00_FF) | (@as(u32, b) << 8);
        return self;
    }
    pub fn setA(self: *Self, a: u8) *Self {
        self.data = (self.data & 0xFF_FF_FF_00) | @as(u32, a);
        return self;
    }

    pub fn percentRgba(self: *Self, percent: usize) *Self {
        var r, var g, var b, var a = self.asRgbaTuple();
        r = @intCast(@as(usize, @intCast(r)) * percent / 100);
        g = @intCast(@as(usize, @intCast(g)) * percent / 100);
        b = @intCast(@as(usize, @intCast(b)) * percent / 100);
        a = @intCast(@as(usize, @intCast(b)) * percent / 100);
        _ = self.setR(r);
        _ = self.setG(g);
        _ = self.setB(b);
        _ = self.setA(a);
        return self;
    }

    const red = fromRgb(255, 0, 0);
    const black = fromRgb(0, 0, 0);
    const white = fromRgb(255, 255, 255);

    pub fn fromRgba(r: u8, g: u8, b: u8, a: u8) Self {
        return Self{ .data = ((@as(u32, r) << 24) |
            (@as(u32, g) << 16) |
            (@as(u32, b) << 8) |
            (@as(u32, a) << 0)) };
    }

    pub fn fromRgb(
        r: u8,
        g: u8,
        b: u8,
    ) Self {
        return fromRgba(r, g, b, 255);
    }
};

const line_max_length = 20;
const Line = struct {
    buffer: ring_buffer.RingBuffer(line_max_length) = ring_buffer.RingBuffer(line_max_length){},
    top_char_pos: struct { u16, i32 },

    /// returns true, if Line must be resetted
    pub fn drawLine(self: Line, termHeight: u16, writer: *std.Io.Writer) !bool {
        const len = self.buffer.len;
        if (self.top_char_pos.@"1" > termHeight) return true;

        for (0..len) |i| {
            const char = self.buffer.get(i).?;
            const x, const y_top = self.top_char_pos;
            const y = y_top + @as(i32, @intCast(i));
            if (y > termHeight or y < 1) continue;

            var color = Color.white;
            var bg_color = Color.fromRgb(0x0c, 0x0c, 0x0c);
            if (i < len - 1) {
                const strength = linearInterpolation(usize, i, 0, len - 1, 10, 100); // len - 2, because second last should be brightest
                color = Color.fromRgb(0x40, 0xff, 0x40);
                _ = color.percentRgba(strength);

                bg_color = Color.fromRgb(0x0, 0x10, 0x0);
                const bg_strength = linearInterpolation(usize, i, 0, len - 1, 20, 60); // len - 2, because second last should be brightest
                _ = bg_color.percentRgba(bg_strength);
            }
            try writer.print(ansi.bg_rgb_seq, bg_color.asRgbTuple());

            try writer.print(ansi.fg_rgb_seq, color.asRgbTuple());
            try ansi.writeCursorPosition(writer, x, y);
            try writer.print("{u}", .{char});
        }

        return false;
    }

    pub fn reset(self: *Line, new_x: u16, new_y: i32, rand: std.Random) void {
        self.top_char_pos = .{ new_x, new_y };
        self.buffer.reset();
        for (0..line_max_length) |_| self.buffer.add(getRandomChar(rand));
    }

    pub fn next(self: *Line, char: u21) void {
        self.buffer.add(char);
        self.top_char_pos.@"1" += 1;
    }
};
