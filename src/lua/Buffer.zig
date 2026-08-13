const std = @import("std");
const c = @import("c");
const State = @import("State.zig");
const Buffer = @This();

B: c.luaL_Buffer,

pub fn init(self: *Buffer, state: *State) void {
    c.luaL_buffinit(state.L, &self.B);
}

pub fn initSize(self: *Buffer, state: *State, sz: usize) []u8 {
    const ptr = c.luaL_buffinitsize(state.L, &self.B, sz);
    return ptr[0..sz];
}

pub fn addChar(self: *Buffer, ch: u8) void {
    if (self.B.n >= self.B.size) {
        _ = c.luaL_prepbuffsize(&self.B, 1);
    }
    self.B.b[self.B.n] = @intCast(ch);
    self.B.n += 1;
}

pub fn addString(self: *Buffer, string: []const u8) void {
    c.luaL_addlstring(&self.B, string.ptr, string.len);
}

pub fn addValue(self: *Buffer) void {
    c.luaL_addvalue(&self.B);
}

pub fn addGsub(self: *Buffer, s: [:0]const u8, p: [:0]const u8, r: [:0]const u8) void {
    c.luaL_addgsub(&self.B, s.ptr, p.ptr, r.ptr);
}

pub fn prepBufferSize(self: *Buffer, sz: usize) [*]u8 {
    return @ptrCast(c.luaL_prepbuffsize(&self.B, sz));
}

pub fn addSize(self: *Buffer, sz: usize) void {
    self.B.n += sz;
}

pub fn pushResult(self: *Buffer) void {
    c.luaL_pushresult(&self.B);
}

pub fn pushResultSize(self: *Buffer, sz: usize) void {
    c.luaL_pushresultsize(&self.B, sz);
}

pub fn len(self: *const Buffer) usize {
    return self.B.n;
}

const testing = std.testing;

test "Lua: Buffer Operations" {
    var s = try State.init();
    defer s.deinit();

    var b: Buffer = undefined;
    b.init(&s);
    b.addString("Hello, ");
    b.addChar('Z');
    b.addChar('i');
    b.addChar('g');
    b.addString("!");

    try testing.expectEqual(11, b.len());

    b.pushResult();
    try testing.expectEqualStrings("Hello, Zig!", s.toString(-1).?);
    s.pop(1);

    // Test addValue
    var b2: Buffer = undefined;
    b2.init(&s);
    b2.addString("Score: ");
    s.pushInteger(100);
    b2.addValue(); // pops 100 from stack and appends to buffer

    b2.pushResult();
    try testing.expectEqualStrings("Score: 100", s.toString(-1).?);
    s.pop(1);

    // Test addGsub
    var b3: Buffer = undefined;
    b3.init(&s);
    b3.addGsub("apple banana apple", "apple", "orange");
    b3.pushResult();
    try testing.expectEqualStrings("orange banana orange", s.toString(-1).?);
    s.pop(1);
}
