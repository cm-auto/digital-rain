pub const esc_byte = "\x1b";
pub const csi_seq = esc_byte ++ "[";
// enter alternative buffer
// ESC[?1049h
pub const enter_alt_buffer_seq = csi_seq ++ "?1049h";
// exit alternative buffer
// ESC[?1049l
pub const exit_alt_buffer_seq = csi_seq ++ "?1049l";
// const exitAltBufferSeq = std.fmt.comptimePrint("{s}?1049l", .{escSeq});
// CSI n ; m H -> n = row, m = column. 1 based
pub const cursor_position_seq = csi_seq ++ "{};{}H";
const std = @import("std");
pub inline fn writeCursorPosition(writer: *std.Io.Writer, x: anytype, y: anytype) std.Io.Writer.Error!void {
    try writer.print(cursor_position_seq, .{ y, x });
}
// CSI n J
// 0 or missing from cursor to end of screen
// 1 from cursor to beginning of screen
// 2 entire screen
// 3 entire screen and delete scrollback buffer (not supported by everything, for example vscode terminal and alacritty)
pub const erase_in_display = csi_seq ++ {} ++ "J";
pub const clear_display = csi_seq ++ "2J";

// CSI ? 25 h
pub const show_cursor = csi_seq ++ "?25h";
// CSI ? 25 l
pub const hide_cursor = csi_seq ++ "?25l";

pub const fg_rgb_seq = csi_seq ++ "38;2;{};{};{}m";
pub const fg_reset_seq = csi_seq ++ "39m";
pub const bg_rgb_seq = csi_seq ++ "48;2;{};{};{}m";
pub const bg_reset_seq = csi_seq ++ "49m";
pub const reset_seq = csi_seq ++ "0m";
