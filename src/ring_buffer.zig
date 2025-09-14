pub fn RingBuffer(comptime size: usize) type {
    return struct {
        const Self = @This();
        // u21 to support unicode glyphs
        buffer: [size]u21 = undefined,
        start_index: usize = 0,
        len: usize = 0,

        pub fn get(self: Self, index: usize) ?u21 {
            if (index > self.len or index > size) return null;

            return self.buffer[(self.start_index + index) % size];
        }

        pub fn add(self: *Self, value: u21) void {
            if (self.len < size) {
                self.buffer[self.len] = value;
                self.len += 1;
                return;
            }
            self.buffer[self.start_index] = value;
            self.start_index += 1;
            self.start_index %= size;
        }

        pub fn set(self: *Self, index: usize, value: u21) ?void {
            if (index >= self.len or index >= size) return null;

            self.buffer[(self.start_index + index) % size] = value;
        }

        pub fn reset(self: *Self) void {
            self.start_index = 0;
            self.len = 0;
        }
    };
}
