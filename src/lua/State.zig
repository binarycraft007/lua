const std = @import("std");
const c = @import("c");
const lua = @import("../lua.zig");
const Type = lua.Type;
const ArithOp = lua.ArithOp;
const CompareOp = lua.CompareOp;
const GcOption = lua.GcOption;
const ThreadStatus = lua.ThreadStatus;

pub const Error = error{
    Yield,
    RuntimeError,
    SyntaxError,
    MemoryError,
    ErrorHandlerError,
    FileError,
    Unknown,
};

pub const State = @This();

L: *c.lua_State,

// -------------------------------------------------------------------------
// Initialization and Lifecycle
// -------------------------------------------------------------------------

const AllocatorWrapper = struct {
    allocator: std.mem.Allocator,
};

pub const LuaAlignment: usize = @max(@alignOf(std.c.max_align_t), 16);

fn zigLuaAlloc(ud: ?*anyopaque, ptr: ?*anyopaque, osize: usize, nsize: usize) callconv(.c) ?*anyopaque {
    const wrapper: *AllocatorWrapper = @ptrCast(@alignCast(ud orelse return null));
    const allocator = wrapper.allocator;

    if (ptr) |p| {
        const old_slice: []align(LuaAlignment) u8 = @as([*]align(LuaAlignment) u8, @ptrCast(@alignCast(p)))[0..osize];
        if (nsize == 0) {
            allocator.free(old_slice);
            return null;
        } else {
            const new_slice = allocator.realloc(old_slice, nsize) catch return null;
            return new_slice.ptr;
        }
    } else {
        if (nsize == 0) return null;
        const new_slice = allocator.alignedAlloc(u8, .fromByteUnits(LuaAlignment), nsize) catch return null;
        return new_slice.ptr;
    }
}

pub fn init() !State {
    return .{ .L = c.luaL_newstate() orelse return error.OutOfMemory };
}

pub fn initWithAlloc(allocator: std.mem.Allocator) !State {
    return initWithAllocOptions(allocator, 0);
}

pub fn initWithAllocOptions(allocator: std.mem.Allocator, seed: u32) !State {
    const wrapper = try allocator.create(AllocatorWrapper);
    errdefer allocator.destroy(wrapper);
    wrapper.allocator = allocator;

    const L = c.lua_newstate(zigLuaAlloc, wrapper, seed) orelse {
        allocator.destroy(wrapper);
        return error.OutOfMemory;
    };
    return .{ .L = L };
}

pub const initWithAllocator = initWithAlloc;

pub fn deinit(self: *State) void {
    var ud: ?*anyopaque = null;
    const alloc_fn = c.lua_getallocf(self.L, &ud);
    c.lua_close(self.L);
    if (alloc_fn == zigLuaAlloc and ud != null) {
        const wrapper: *AllocatorWrapper = @ptrCast(@alignCast(ud.?));
        const alloc = wrapper.allocator;
        alloc.destroy(wrapper);
    }
}

pub fn openLibs(self: *State) void {
    c.luaL_openlibs(self.L);
}

pub fn requireF(self: *State, modname: [:0]const u8, openf: c.lua_CFunction, glb: bool) void {
    c.luaL_requiref(self.L, modname.ptr, openf, if (glb) 1 else 0);
}

pub fn atPanic(self: *State, panicf: c.lua_CFunction) ?c.lua_CFunction {
    return c.lua_atpanic(self.L, panicf);
}

pub fn version(self: *State) c.lua_Number {
    return c.lua_version(self.L);
}

pub fn setAllocFunction(self: *State, alloc_fn: c.lua_Alloc, ud: ?*anyopaque) void {
    c.lua_setallocf(self.L, alloc_fn, ud);
}

pub fn getAllocFunction(self: *State, ud: ?*?*anyopaque) c.lua_Alloc {
    var raw_ud: ?*anyopaque = null;
    const f = c.lua_getallocf(self.L, &raw_ud);
    if (ud) |u| u.* = raw_ud;
    return f;
}

// -------------------------------------------------------------------------
// Stack Manipulation
// -------------------------------------------------------------------------

pub fn getTop(self: *State) c_int {
    return c.lua_gettop(self.L);
}

pub fn setTop(self: *State, idx: c_int) void {
    c.lua_settop(self.L, idx);
}

pub fn pop(self: *State, n: c_int) void {
    c.lua_settop(self.L, -n - 1);
}

pub fn pushValue(self: *State, idx: c_int) void {
    c.lua_pushvalue(self.L, idx);
}

pub fn rotate(self: *State, idx: c_int, n: c_int) void {
    c.lua_rotate(self.L, idx, n);
}

pub fn copy(self: *State, from_idx: c_int, to_idx: c_int) void {
    c.lua_copy(self.L, from_idx, to_idx);
}

pub fn checkStack(self: *State, n: c_int) bool {
    return c.lua_checkstack(self.L, n) != 0;
}

pub fn checkStackMsg(self: *State, sz: c_int, msg: [:0]const u8) void {
    c.luaL_checkstack(self.L, sz, msg.ptr);
}

pub fn xMove(self: *State, dest: *State, n: c_int) void {
    c.lua_xmove(self.L, dest.L, n);
}

pub fn insert(self: *State, idx: c_int) void {
    self.rotate(idx, 1);
}

pub fn remove(self: *State, idx: c_int) void {
    self.rotate(idx, -1);
    self.pop(1);
}

pub fn replace(self: *State, idx: c_int) void {
    self.copy(-1, idx);
    self.pop(1);
}

pub fn absIndex(self: *State, idx: c_int) c_int {
    return c.lua_absindex(self.L, idx);
}

// -------------------------------------------------------------------------
// Type Inspection
// -------------------------------------------------------------------------

pub fn getType(self: *State, idx: c_int) Type {
    return @enumFromInt(c.lua_type(self.L, idx));
}

pub fn typeName(self: *State, tp: Type) [:0]const u8 {
    const ptr = c.lua_typename(self.L, @intFromEnum(tp));
    return std.mem.span(ptr);
}

pub fn typeOf(self: *State, idx: c_int) [:0]const u8 {
    const ptr = c.luaL_typename(self.L, idx);
    return std.mem.span(ptr);
}

pub fn isNil(self: *State, idx: c_int) bool {
    return self.getType(idx) == .nil;
}

pub fn isBoolean(self: *State, idx: c_int) bool {
    return self.getType(idx) == .boolean;
}

pub fn isNumber(self: *State, idx: c_int) bool {
    return c.lua_isnumber(self.L, idx) != 0;
}

pub fn isInteger(self: *State, idx: c_int) bool {
    return c.lua_isinteger(self.L, idx) != 0;
}

pub fn isString(self: *State, idx: c_int) bool {
    return c.lua_isstring(self.L, idx) != 0;
}

pub fn isTable(self: *State, idx: c_int) bool {
    return self.getType(idx) == .table;
}

pub fn isFunction(self: *State, idx: c_int) bool {
    return self.getType(idx) == .function;
}

pub fn isCFunction(self: *State, idx: c_int) bool {
    return c.lua_iscfunction(self.L, idx) != 0;
}

pub fn isUserdata(self: *State, idx: c_int) bool {
    return c.lua_isuserdata(self.L, idx) != 0;
}

pub fn isLightUserdata(self: *State, idx: c_int) bool {
    return self.getType(idx) == .lightuserdata;
}

pub fn isThread(self: *State, idx: c_int) bool {
    return self.getType(idx) == .thread;
}

pub fn isNone(self: *State, idx: c_int) bool {
    return self.getType(idx) == .none;
}

pub fn isNoneOrNil(self: *State, idx: c_int) bool {
    return @intFromEnum(self.getType(idx)) <= 0;
}

// -------------------------------------------------------------------------
// Value Conversion (Stack -> Zig/C)
// -------------------------------------------------------------------------

pub fn toInteger(self: *State, idx: c_int) c.lua_Integer {
    return c.lua_tointegerx(self.L, idx, null);
}

pub fn toIntegerX(self: *State, idx: c_int) ?c.lua_Integer {
    var isnum: c_int = 0;
    const val = c.lua_tointegerx(self.L, idx, &isnum);
    if (isnum == 0) return null;
    return val;
}

pub fn toNumber(self: *State, idx: c_int) c.lua_Number {
    return c.lua_tonumberx(self.L, idx, null);
}

pub fn toNumberX(self: *State, idx: c_int) ?c.lua_Number {
    var isnum: c_int = 0;
    const val = c.lua_tonumberx(self.L, idx, &isnum);
    if (isnum == 0) return null;
    return val;
}

pub fn toBoolean(self: *State, idx: c_int) bool {
    return c.lua_toboolean(self.L, idx) != 0;
}

pub fn toString(self: *State, idx: c_int) ?[]const u8 {
    var str_len: usize = 0;
    const ptr = c.lua_tolstring(self.L, idx, &str_len);
    if (ptr == null) return null;
    return ptr[0..str_len];
}

pub fn toCFunction(self: *State, idx: c_int) ?c.lua_CFunction {
    return c.lua_tocfunction(self.L, idx);
}

pub fn toUserdata(self: *State, idx: c_int) ?*anyopaque {
    return c.lua_touserdata(self.L, idx);
}

pub fn toPointer(self: *State, idx: c_int) ?*const anyopaque {
    return c.lua_topointer(self.L, idx);
}

pub fn toThread(self: *State, idx: c_int) ?State {
    const th = c.lua_tothread(self.L, idx);
    if (th == null) return null;
    return .{ .L = th.? };
}

pub fn rawLen(self: *State, idx: c_int) c.lua_Unsigned {
    return c.lua_rawlen(self.L, idx);
}

pub fn lenL(self: *State, idx: c_int) c.lua_Integer {
    return c.luaL_len(self.L, idx);
}

pub fn len(self: *State, idx: c_int) void {
    c.lua_len(self.L, idx);
}

// -------------------------------------------------------------------------
// Pushing Values (Zig/C -> Stack)
// -------------------------------------------------------------------------

pub fn pushNil(self: *State) void {
    c.lua_pushnil(self.L);
}

pub fn pushBoolean(self: *State, value: bool) void {
    c.lua_pushboolean(self.L, if (value) 1 else 0);
}

pub fn pushInteger(self: *State, value: c.lua_Integer) void {
    c.lua_pushinteger(self.L, value);
}

pub fn pushNumber(self: *State, value: c.lua_Number) void {
    c.lua_pushnumber(self.L, value);
}

pub fn pushString(self: *State, string: []const u8) void {
    _ = c.lua_pushlstring(self.L, string.ptr, string.len);
}

pub fn pushCFunction(self: *State, @"fn": c.lua_CFunction) void {
    c.lua_pushcclosure(self.L, @"fn", 0);
}

pub fn pushCClosure(self: *State, @"fn": c.lua_CFunction, n: c_int) void {
    c.lua_pushcclosure(self.L, @"fn", n);
}

pub fn pushLightUserdata(self: *State, p: ?*anyopaque) void {
    c.lua_pushlightuserdata(self.L, p);
}

pub fn pushThread(self: *State) bool {
    return c.lua_pushthread(self.L) == 1;
}

pub fn pushGlobalTable(self: *State) void {
    _ = c.lua_rawgeti(self.L, c.LUA_REGISTRYINDEX, c.LUA_RIDX_GLOBALS);
}

pub fn pushFail(self: *State) void {
    c.lua_pushnil(self.L);
}

// -------------------------------------------------------------------------
// Generic / Ergonomic Push, To, Check
// -------------------------------------------------------------------------

pub fn push(self: *State, value: anytype) void {
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .void => self.pushNil(),
        .null => self.pushNil(),
        .bool => self.pushBoolean(value),
        .int, .comptime_int => self.pushInteger(@intCast(value)),
        .float, .comptime_float => self.pushNumber(@floatCast(value)),
        .optional => {
            if (value) |v| {
                self.push(v);
            } else {
                self.pushNil();
            }
        },
        .pointer => |ptr_info| {
            switch (ptr_info.size) {
                .slice => {
                    if (ptr_info.child == u8) {
                        self.pushString(value);
                    } else {
                        @compileError("Unsupported slice type for push: " ++ @typeName(T));
                    }
                },
                .one => {
                    switch (@typeInfo(ptr_info.child)) {
                        .array => |arr| {
                            if (arr.child == u8) {
                                self.pushString(value);
                            } else {
                                @compileError("Unsupported array pointer for push: " ++ @typeName(T));
                            }
                        },
                        .@"fn" => {
                            if (T == c.lua_CFunction) {
                                self.pushCFunction(value);
                            } else {
                                @compileError("Use wrap() or pushFunction() to push Zig functions");
                            }
                        },
                        else => {
                            self.pushLightUserdata(@ptrCast(@constCast(value)));
                        },
                    }
                },
                .c => {
                    if (ptr_info.child == u8) {
                        self.pushString(std.mem.span(value));
                    } else {
                        self.pushLightUserdata(@ptrCast(@constCast(value)));
                    }
                },
                else => @compileError("Unsupported pointer type for push: " ++ @typeName(T)),
            }
        },
        .@"enum" => {
            self.pushString(@tagName(value));
        },
        .@"struct" => |st| {
            if (st.is_tuple) {
                self.createTable(@intCast(st.fields.len), 0);
                inline for (st.fields, 0..) |field, i| {
                    self.push(@field(value, field.name));
                    self.rawSetI(-2, @intCast(i + 1));
                }
            } else {
                self.createTable(0, @intCast(st.fields.len));
                inline for (st.fields) |field| {
                    self.push(@field(value, field.name));
                    self.setField(-2, field.name);
                }
            }
        },
        else => @compileError("Unsupported type for push: " ++ @typeName(T)),
    }
}

pub fn to(self: *State, comptime T: type, idx: c_int) ?T {
    if (T == State) return self.*;
    if (T == *State) return self;
    switch (@typeInfo(T)) {
        .bool => {
            if (!self.isBoolean(idx)) return null;
            return self.toBoolean(idx);
        },
        .int => {
            var isnum: c_int = 0;
            const val = c.lua_tointegerx(self.L, idx, &isnum);
            if (isnum == 0) return null;
            return std.math.cast(T, val);
        },
        .float => {
            var isnum: c_int = 0;
            const val = c.lua_tonumberx(self.L, idx, &isnum);
            if (isnum == 0) return null;
            return @floatCast(val);
        },
        .pointer => |ptr_info| {
            if (ptr_info.size == .slice and ptr_info.child == u8) {
                return self.toString(idx);
            } else if (ptr_info.size == .one) {
                if (ptr_info.child == anyopaque) {
                    return self.toUserdata(idx);
                }
                const ptr = self.toUserdata(idx) orelse return null;
                return @ptrCast(@alignCast(ptr));
            }
            return null;
        },
        .optional => |opt_info| {
            if (self.isNil(idx) or self.isNone(idx)) return null;
            return self.to(opt_info.child, idx);
        },
        .@"enum" => {
            if (self.toString(idx)) |str| {
                return std.meta.stringToEnum(T, str);
            }
            return null;
        },
        .@"struct" => |st| {
            if (!self.isTable(idx)) return null;
            var result: T = undefined;
            if (st.is_tuple) {
                inline for (st.fields, 0..) |field, i| {
                    _ = self.rawGetI(idx, @intCast(i + 1));
                    @field(result, field.name) = self.to(field.type, -1) orelse {
                        self.pop(1);
                        return null;
                    };
                    self.pop(1);
                }
            } else {
                inline for (st.fields) |field| {
                    _ = self.getField(idx, field.name);
                    @field(result, field.name) = self.to(field.type, -1) orelse {
                        self.pop(1);
                        return null;
                    };
                    self.pop(1);
                }
            }
            return result;
        },
        else => return null,
    }
}

pub fn check(self: *State, comptime T: type, arg: c_int) T {
    if (T == State) return self.*;
    if (T == *State) return self;
    switch (@typeInfo(T)) {
        .bool => {
            self.checkType(arg, .boolean);
            return self.toBoolean(arg);
        },
        .int => {
            const val = self.checkInteger(arg);
            return @intCast(val);
        },
        .float => {
            const val = self.checkNumber(arg);
            return @floatCast(val);
        },
        .pointer => |ptr_info| {
            if (ptr_info.size == .slice and ptr_info.child == u8) {
                return self.checkString(arg);
            } else if (ptr_info.size == .one) {
                if (ptr_info.child == anyopaque) {
                    self.checkType(arg, .userdata);
                    return self.toUserdata(arg).?;
                }
                const ptr = self.toUserdata(arg) orelse {
                    self.typeError(arg, @typeName(ptr_info.child));
                };
                return @ptrCast(@alignCast(ptr));
            }
            @compileError("Unsupported pointer type for check: " ++ @typeName(T));
        },
        .optional => |opt_info| {
            if (self.isNil(arg) or self.isNone(arg)) return null;
            return self.check(opt_info.child, arg);
        },
        .@"enum" => {
            const str = self.checkString(arg);
            return std.meta.stringToEnum(T, str) orelse {
                _ = c.luaL_error(self.L, "invalid option '%s'", str.ptr);
                unreachable;
            };
        },
        .@"struct" => |st| {
            self.checkType(arg, .table);
            var result: T = undefined;
            if (st.is_tuple) {
                inline for (st.fields, 0..) |field, i| {
                    _ = self.rawGetI(arg, @intCast(i + 1));
                    @field(result, field.name) = self.check(field.type, -1);
                    self.pop(1);
                }
            } else {
                inline for (st.fields) |field| {
                    _ = self.getField(arg, field.name);
                    @field(result, field.name) = self.check(field.type, -1);
                    self.pop(1);
                }
            }
            return result;
        },
        else => @compileError("Unsupported type for check: " ++ @typeName(T)),
    }
}

// -------------------------------------------------------------------------
// Zig Function Wrapping
// -------------------------------------------------------------------------

pub fn wrap(comptime func: anytype) c.lua_CFunction {
    const FnType = @TypeOf(func);
    const fn_info = switch (@typeInfo(FnType)) {
        .@"fn" => |info| info,
        else => @compileError("wrap expects a function"),
    };

    const Wrapper = struct {
        fn cCallback(L: ?*c.lua_State) callconv(.c) c_int {
            var state = State{ .L = L.? };
            var args: std.meta.ArgsTuple(FnType) = undefined;

            comptime var lua_arg_offset: c_int = 1;
            inline for (fn_info.params, 0..) |param, i| {
                const PType = param.type orelse @compileError("generic parameters not supported");
                if (PType == *State) {
                    args[i] = &state;
                } else if (PType == State) {
                    args[i] = state;
                } else {
                    args[i] = state.check(PType, lua_arg_offset);
                    lua_arg_offset += 1;
                }
            }

            const ReturnType = fn_info.return_type orelse void;
            if (@typeInfo(ReturnType) == .error_union) {
                const res = @call(.auto, func, args) catch |err| {
                    const err_name = @errorName(err);
                    _ = c.lua_pushlstring(state.L, err_name.ptr, err_name.len);
                    _ = c.lua_error(state.L);
                    return 0;
                };
                const PayloadType = @typeInfo(ReturnType).error_union.payload;
                return pushReturnValue(&state, PayloadType, res);
            } else {
                const res = @call(.auto, func, args);
                return pushReturnValue(&state, ReturnType, res);
            }
        }

        fn pushReturnValue(state: *State, comptime RetType: type, res: RetType) c_int {
            if (RetType == void) {
                return 0;
            }
            if (RetType == c_int) {
                return res;
            }
            switch (@typeInfo(RetType)) {
                .@"struct" => |st| {
                    if (st.is_tuple) {
                        inline for (st.fields) |field| {
                            state.push(@field(res, field.name));
                        }
                        return @intCast(st.fields.len);
                    } else {
                        state.push(res);
                        return 1;
                    }
                },
                else => {
                    state.push(res);
                    return 1;
                },
            }
        }
    };

    return Wrapper.cCallback;
}

pub fn pushFunction(self: *State, comptime func: anytype) void {
    self.pushCFunction(wrap(func));
}

pub fn registerFunction(self: *State, name: [:0]const u8, comptime func: anytype) void {
    self.pushFunction(func);
    self.setGlobal(name);
}

// -------------------------------------------------------------------------
// Table Manipulation
// -------------------------------------------------------------------------

pub fn newTable(self: *State) void {
    self.createTable(0, 0);
}

pub fn createTable(self: *State, narr: c_int, nrec: c_int) void {
    c.lua_createtable(self.L, narr, nrec);
}

pub fn setTable(self: *State, idx: c_int) void {
    c.lua_settable(self.L, idx);
}

pub fn getTable(self: *State, idx: c_int) Type {
    return @enumFromInt(c.lua_gettable(self.L, idx));
}

pub fn setField(self: *State, idx: c_int, key: [:0]const u8) void {
    c.lua_setfield(self.L, idx, key.ptr);
}

pub fn getField(self: *State, idx: c_int, key: [:0]const u8) Type {
    return @enumFromInt(c.lua_getfield(self.L, idx, key.ptr));
}

pub fn setI(self: *State, idx: c_int, n: c.lua_Integer) void {
    c.lua_seti(self.L, idx, n);
}

pub fn getI(self: *State, idx: c_int, n: c.lua_Integer) Type {
    return @enumFromInt(c.lua_geti(self.L, idx, n));
}

pub fn rawGet(self: *State, idx: c_int) Type {
    return @enumFromInt(c.lua_rawget(self.L, idx));
}

pub fn rawSet(self: *State, idx: c_int) void {
    c.lua_rawset(self.L, idx);
}

pub fn rawGetI(self: *State, idx: c_int, n: c.lua_Integer) Type {
    return @enumFromInt(c.lua_rawgeti(self.L, idx, n));
}

pub fn rawSetI(self: *State, idx: c_int, n: c.lua_Integer) void {
    c.lua_rawseti(self.L, idx, n);
}

pub fn rawGetP(self: *State, idx: c_int, p: ?*const anyopaque) Type {
    return @enumFromInt(c.lua_rawgetp(self.L, idx, p));
}

pub fn rawSetP(self: *State, idx: c_int, p: ?*const anyopaque) void {
    c.lua_rawsetp(self.L, idx, p);
}

pub fn next(self: *State, idx: c_int) bool {
    return c.lua_next(self.L, idx) != 0;
}

pub fn getSubTable(self: *State, idx: c_int, fname: [:0]const u8) bool {
    return c.luaL_getsubtable(self.L, idx, fname.ptr) != 0;
}

pub fn setFuncs(self: *State, funcs: [*:null]const c.luaL_Reg, nup: c_int) void {
    c.luaL_setfuncs(self.L, funcs, nup);
}

// -------------------------------------------------------------------------
// Global Variables
// -------------------------------------------------------------------------

pub fn getGlobal(self: *State, name: [:0]const u8) Type {
    return @enumFromInt(c.lua_getglobal(self.L, name.ptr));
}

pub fn setGlobal(self: *State, name: [:0]const u8) void {
    c.lua_setglobal(self.L, name.ptr);
}

pub fn register(self: *State, name: [:0]const u8, @"fn": c.lua_CFunction) void {
    self.pushCFunction(@"fn");
    self.setGlobal(name);
}

// -------------------------------------------------------------------------
// Metatables and Userdata
// -------------------------------------------------------------------------

pub fn getMetatable(self: *State, objindex: c_int) bool {
    return c.lua_getmetatable(self.L, objindex) == 1;
}

pub fn setMetatable(self: *State, objindex: c_int) bool {
    return c.lua_setmetatable(self.L, objindex) != 0;
}

pub fn newMetatable(self: *State, tname: [:0]const u8) bool {
    return c.luaL_newmetatable(self.L, tname.ptr) != 0;
}

pub fn setMetatableName(self: *State, tname: [:0]const u8) void {
    c.luaL_setmetatable(self.L, tname.ptr);
}

pub fn getMetafield(self: *State, objindex: c_int, e: [:0]const u8) Type {
    return @enumFromInt(c.luaL_getmetafield(self.L, objindex, e.ptr));
}

pub fn callMeta(self: *State, objindex: c_int, e: [:0]const u8) bool {
    return c.luaL_callmeta(self.L, objindex, e.ptr) != 0;
}

pub fn newUserdata(self: *State, comptime T: type) *T {
    return self.newUserdataUv(T, 1);
}

pub fn newUserdataUv(self: *State, comptime T: type, nuvalue: c_int) *T {
    const ptr = c.lua_newuserdatauv(self.L, @sizeOf(T), nuvalue);
    return @ptrCast(@alignCast(ptr));
}

pub fn checkUserdata(self: *State, comptime T: type, arg: c_int, tname: [:0]const u8) *T {
    const ptr = c.luaL_checkudata(self.L, arg, tname.ptr);
    return @ptrCast(@alignCast(ptr));
}

pub fn testUserdata(self: *State, comptime T: type, arg: c_int, tname: [:0]const u8) ?*T {
    const ptr = c.luaL_testudata(self.L, arg, tname.ptr);
    if (ptr == null) return null;
    return @ptrCast(@alignCast(ptr));
}

pub fn createUserdata(self: *State, comptime T: type, val: T, tname: ?[:0]const u8) *T {
    const ptr = self.newUserdata(T);
    ptr.* = val;
    if (tname) |name| {
        self.setMetatableName(name);
    }
    return ptr;
}

pub fn getUserValue(self: *State, idx: c_int, n: c_int) Type {
    return @enumFromInt(c.lua_getiuservalue(self.L, idx, n));
}

pub fn setUserValue(self: *State, idx: c_int, n: c_int) bool {
    return c.lua_setiuservalue(self.L, idx, n) != 0;
}

// -------------------------------------------------------------------------
// Comparisons and Arithmetic
// -------------------------------------------------------------------------

pub fn arith(self: *State, op: ArithOp) void {
    c.lua_arith(self.L, @intFromEnum(op));
}

pub fn compare(self: *State, idx1: c_int, idx2: c_int, op: CompareOp) bool {
    return c.lua_compare(self.L, idx1, idx2, @intFromEnum(op)) != 0;
}

pub fn rawEqual(self: *State, idx1: c_int, idx2: c_int) bool {
    return c.lua_rawequal(self.L, idx1, idx2) != 0;
}

pub fn equal(self: *State, idx1: c_int, idx2: c_int) bool {
    return self.compare(idx1, idx2, .eq);
}

pub fn lessThan(self: *State, idx1: c_int, idx2: c_int) bool {
    return self.compare(idx1, idx2, .lt);
}

pub fn lessOrEqual(self: *State, idx1: c_int, idx2: c_int) bool {
    return self.compare(idx1, idx2, .le);
}

// -------------------------------------------------------------------------
// Loading, Calling and Executing
// -------------------------------------------------------------------------

pub fn loadString(self: *State, string: [:0]const u8) Error!void {
    const ret = c.luaL_loadstring(self.L, string.ptr);
    if (ret != c.LUA_OK) {
        @branchHint(.unlikely);
        return getLuaError(ret);
    }
}

pub fn loadBuffer(self: *State, buff: []const u8, name: [:0]const u8) Error!void {
    const ret = c.luaL_loadbufferx(self.L, buff.ptr, buff.len, name.ptr, null);
    if (ret != c.LUA_OK) {
        @branchHint(.unlikely);
        return getLuaError(ret);
    }
}

pub fn loadBufferMode(self: *State, buff: []const u8, name: [:0]const u8, mode: [:0]const u8) Error!void {
    const ret = c.luaL_loadbufferx(self.L, buff.ptr, buff.len, name.ptr, mode.ptr);
    if (ret != c.LUA_OK) {
        @branchHint(.unlikely);
        return getLuaError(ret);
    }
}

pub fn loadFile(self: *State, filename: [:0]const u8) Error!void {
    const ret = c.luaL_loadfilex(self.L, filename.ptr, null);
    if (ret != c.LUA_OK) {
        @branchHint(.unlikely);
        return getLuaError(ret);
    }
}

pub fn loadFileMode(self: *State, filename: [:0]const u8, mode: [:0]const u8) Error!void {
    const ret = c.luaL_loadfilex(self.L, filename.ptr, mode.ptr);
    if (ret != c.LUA_OK) {
        @branchHint(.unlikely);
        return getLuaError(ret);
    }
}

pub fn doString(self: *State, string: [:0]const u8) Error!void {
    try self.loadString(string);
    try self.pcall(0, c.LUA_MULTRET, 0);
}

pub fn doFile(self: *State, filename: [:0]const u8) Error!void {
    try self.loadFile(filename);
    try self.pcall(0, c.LUA_MULTRET, 0);
}

pub fn call(self: *State, nargs: c_int, nresults: c_int) void {
    c.lua_callk(self.L, nargs, nresults, 0, null);
}

pub fn callK(self: *State, nargs: c_int, nresults: c_int, ctx: c.lua_KContext, k: c.lua_KFunction) void {
    c.lua_callk(self.L, nargs, nresults, ctx, k);
}

pub fn pcall(self: *State, nargs: c_int, nresults: c_int, errfunc: c_int) Error!void {
    const ret = c.lua_pcallk(self.L, nargs, nresults, errfunc, 0, null);
    if (ret != c.LUA_OK) {
        @branchHint(.unlikely);
        return getLuaError(ret);
    }
}

pub fn pcallK(self: *State, nargs: c_int, nresults: c_int, errfunc: c_int, ctx: c.lua_KContext, k: c.lua_KFunction) Error!void {
    const ret = c.lua_pcallk(self.L, nargs, nresults, errfunc, ctx, k);
    if (ret != c.LUA_OK) {
        @branchHint(.unlikely);
        return getLuaError(ret);
    }
}

pub fn dump(self: *State, writer: c.lua_Writer, data: ?*anyopaque, strip: bool) Error!void {
    const ret = c.lua_dump(self.L, writer, data, if (strip) 1 else 0);
    if (ret != 0) {
        return error.RuntimeError;
    }
}

pub fn dumpBytecode(self: *State, allocator: std.mem.Allocator, strip: bool) ![]u8 {
    var list: std.ArrayList(u8) = .empty;
    errdefer list.deinit(allocator);

    const DumpContext = struct {
        allocator: std.mem.Allocator,
        list: *std.ArrayList(u8),
        failed: bool = false,

        fn writer(L: ?*c.lua_State, p: ?*const anyopaque, sz: usize, ud: ?*anyopaque) callconv(.c) c_int {
            _ = L;
            const ctx: *@This() = @ptrCast(@alignCast(ud.?));
            if (sz == 0) return 0;
            const bytes: [*]const u8 = @ptrCast(p.?);
            ctx.list.appendSlice(ctx.allocator, bytes[0..sz]) catch {
                ctx.failed = true;
                return 1;
            };
            return 0;
        }
    };

    var ctx = DumpContext{ .allocator = allocator, .list = &list };
    try self.dump(DumpContext.writer, &ctx, strip);
    if (ctx.failed) return error.OutOfMemory;
    return list.toOwnedSlice(allocator);
}

// -------------------------------------------------------------------------
// Coroutines and Threads
// -------------------------------------------------------------------------

pub fn newThread(self: *State) Error!State {
    const th = c.lua_newthread(self.L) orelse return error.MemoryError;
    return .{ .L = th };
}

pub fn closeThread(self: *State, from: ?*State) Error!void {
    const ret = c.lua_closethread(self.L, if (from) |f| f.L else null);
    if (ret != c.LUA_OK) {
        return getLuaError(ret);
    }
}

pub fn resetThread(self: *State) Error!void {
    try self.closeThread(null);
}

pub fn @"resume"(self: *State, from: ?*State, narg: c_int, nres: *c_int) Error!ThreadStatus {
    const ret = c.lua_resume(self.L, if (from) |f| f.L else null, narg, nres);
    if (ret != c.LUA_OK and ret != c.LUA_YIELD) {
        return getLuaError(ret);
    }
    return @enumFromInt(ret);
}

pub const resumeThread = @"resume";

pub fn status(self: *State) ThreadStatus {
    return @enumFromInt(c.lua_status(self.L));
}

pub fn isYieldable(self: *State) bool {
    return c.lua_isyieldable(self.L) != 0;
}

pub fn yield_(self: *State, nresults: c_int) c_int {
    return c.lua_yieldk(self.L, nresults, 0, null);
}

pub fn yieldK(self: *State, nresults: c_int, ctx: c.lua_KContext, k: c.lua_KFunction) c_int {
    return c.lua_yieldk(self.L, nresults, ctx, k);
}

// -------------------------------------------------------------------------
// Garbage Collection
// -------------------------------------------------------------------------

pub fn gcStop(self: *State) void {
    _ = c.lua_gc(self.L, c.LUA_GCSTOP);
}

pub fn gcRestart(self: *State) void {
    _ = c.lua_gc(self.L, c.LUA_GCRESTART);
}

pub fn gcCollect(self: *State) void {
    _ = c.lua_gc(self.L, c.LUA_GCCOLLECT);
}

pub fn gcCount(self: *State) c_int {
    return c.lua_gc(self.L, c.LUA_GCCOUNT);
}

pub fn gcCountBytes(self: *State) c_int {
    return c.lua_gc(self.L, c.LUA_GCCOUNTB);
}

pub fn gcStep(self: *State, step_size: c_int) bool {
    return c.lua_gc(self.L, c.LUA_GCSTEP, step_size) != 0;
}

pub fn gcIsRunning(self: *State) bool {
    return c.lua_gc(self.L, c.LUA_GCISRUNNING) != 0;
}

pub fn gcGen(self: *State, minormul: c_int, majormul: c_int) void {
    _ = c.lua_gc(self.L, c.LUA_GCGEN, minormul, majormul);
}

pub fn gcInc(self: *State, pause: c_int, stepmul: c_int, stepsize: c_int) void {
    _ = c.lua_gc(self.L, c.LUA_GCINC, pause, stepmul, stepsize);
}

pub fn gcParam(self: *State, param: c_int, value: c_int) c_int {
    return c.lua_gc(self.L, c.LUA_GCPARAM, param, value);
}

// -------------------------------------------------------------------------
// References and Registry
// -------------------------------------------------------------------------

pub fn ref(self: *State, t: c_int) c_int {
    return c.luaL_ref(self.L, t);
}

pub fn unref(self: *State, t: c_int, r: c_int) void {
    c.luaL_unref(self.L, t, r);
}

pub fn refRegistry(self: *State) c_int {
    return self.ref(c.LUA_REGISTRYINDEX);
}

pub fn unrefRegistry(self: *State, r: c_int) void {
    self.unref(c.LUA_REGISTRYINDEX, r);
}

pub fn getRegistry(self: *State, r: c_int) Type {
    return self.rawGetI(c.LUA_REGISTRYINDEX, r);
}

// -------------------------------------------------------------------------
// Auxiliary Checking and Option Helpers
// -------------------------------------------------------------------------

pub fn checkString(self: *State, arg: c_int) []const u8 {
    var len_out: usize = 0;
    const ptr = c.luaL_checklstring(self.L, arg, &len_out);
    return ptr[0..len_out];
}

pub fn checkInteger(self: *State, arg: c_int) c.lua_Integer {
    return c.luaL_checkinteger(self.L, arg);
}

pub fn checkNumber(self: *State, arg: c_int) c.lua_Number {
    return c.luaL_checknumber(self.L, arg);
}

pub fn checkType(self: *State, arg: c_int, t: Type) void {
    c.luaL_checktype(self.L, arg, @intFromEnum(t));
}

pub fn checkAny(self: *State, arg: c_int) void {
    c.luaL_checkany(self.L, arg);
}

pub fn checkOption(self: *State, arg: c_int, def: ?[:0]const u8, comptime list: []const [:0]const u8) c_int {
    const list_c = comptime blk: {
        var arr: [list.len + 1:null]?[*:0]const u8 = undefined;
        for (list, 0..) |item, i| {
            arr[i] = item.ptr;
        }
        arr[list.len] = null;
        break :blk arr;
    };
    return c.luaL_checkoption(self.L, arg, if (def) |d| d.ptr else null, &list_c);
}

pub fn optString(self: *State, arg: c_int, def: ?[:0]const u8) ?[]const u8 {
    var len_out: usize = 0;
    const ptr = c.luaL_optlstring(self.L, arg, if (def) |d| d.ptr else null, &len_out);
    if (ptr == null) return null;
    return ptr[0..len_out];
}

pub fn optInteger(self: *State, arg: c_int, def: c.lua_Integer) c.lua_Integer {
    return c.luaL_optinteger(self.L, arg, def);
}

pub fn optNumber(self: *State, arg: c_int, def: c.lua_Number) c.lua_Number {
    return c.luaL_optnumber(self.L, arg, def);
}

pub fn argCheck(self: *State, cond: bool, arg: c_int, extramsg: [:0]const u8) void {
    if (!cond) {
        _ = c.luaL_argerror(self.L, arg, extramsg.ptr);
    }
}

pub fn argExpected(self: *State, cond: bool, arg: c_int, tname: [:0]const u8) void {
    if (!cond) {
        _ = c.luaL_typeerror(self.L, arg, tname.ptr);
    }
}

// -------------------------------------------------------------------------
// Errors, Warnings, Traceback
// -------------------------------------------------------------------------

pub fn error_(self: *State) noreturn {
    _ = c.lua_error(self.L);
    unreachable;
}

pub fn errorString(self: *State, msg: [:0]const u8) noreturn {
    _ = c.luaL_error(self.L, "%s", msg.ptr);
    unreachable;
}

pub fn argError(self: *State, arg: c_int, extramsg: [:0]const u8) noreturn {
    _ = c.luaL_argerror(self.L, arg, extramsg.ptr);
    unreachable;
}

pub fn typeError(self: *State, arg: c_int, tname: [:0]const u8) noreturn {
    _ = c.luaL_typeerror(self.L, arg, tname.ptr);
    unreachable;
}

pub fn where(self: *State, lvl: c_int) void {
    c.luaL_where(self.L, lvl);
}

pub fn traceback(self: *State, other: ?*State, msg: ?[:0]const u8, level: c_int) void {
    c.luaL_traceback(self.L, if (other) |o| o.L else self.L, if (msg) |m| m.ptr else null, level);
}

pub fn getErrorMessage(self: *State) ?[]const u8 {
    return self.toString(-1);
}

pub fn setWarnFunction(self: *State, f: c.lua_WarnFunction, ud: ?*anyopaque) void {
    c.lua_setwarnf(self.L, f, ud);
}

pub fn warning(self: *State, msg: [:0]const u8, tocont: bool) void {
    c.lua_warning(self.L, msg.ptr, if (tocont) 1 else 0);
}

// -------------------------------------------------------------------------
// String & Number Formatting & Concat
// -------------------------------------------------------------------------

pub fn concat(self: *State, n: c_int) void {
    c.lua_concat(self.L, n);
}

pub fn stringToNumber(self: *State, s: [:0]const u8) usize {
    return c.lua_stringtonumber(self.L, s.ptr);
}

pub fn numberToCString(self: *State, idx: c_int, buff: *[64]u8) usize {
    return @intCast(c.lua_numbertocstring(self.L, idx, buff));
}

pub fn gsub(self: *State, s: [:0]const u8, p: [:0]const u8, r: [:0]const u8) [:0]const u8 {
    const ptr = c.luaL_gsub(self.L, s.ptr, p.ptr, r.ptr);
    return std.mem.span(ptr);
}

// -------------------------------------------------------------------------
// To-be-closed slots and Upvalues
// -------------------------------------------------------------------------

pub fn toclose(self: *State, idx: c_int) void {
    c.lua_toclose(self.L, idx);
}

pub fn closeslot(self: *State, idx: c_int) void {
    c.lua_closeslot(self.L, idx);
}

pub fn upvalueIndex(i: c_int) c_int {
    return c.lua_upvalueindex(i);
}

// -------------------------------------------------------------------------
// Helper: Error code translation
// -------------------------------------------------------------------------

pub fn getLuaError(code: c_int) Error {
    return switch (code) {
        c.LUA_YIELD => error.Yield,
        c.LUA_ERRRUN => error.RuntimeError,
        c.LUA_ERRSYNTAX => error.SyntaxError,
        c.LUA_ERRMEM => error.MemoryError,
        c.LUA_ERRERR => error.ErrorHandlerError,
        c.LUA_ERRFILE => error.FileError,
        else => error.Unknown,
    };
}

// -------------------------------------------------------------------------
// Unit Tests
// -------------------------------------------------------------------------

const testing = std.testing;

test "Lua: Init, Deinit, Version, Alloc" {
    var s = try State.init();
    defer s.deinit();

    const ver = s.version();
    try testing.expect(ver > 500);

    var ud: ?*anyopaque = null;
    const alloc_fn = s.getAllocFunction(&ud);
    try testing.expect(alloc_fn != null);
}

test "Lua: Init with Zig std.mem.Allocator" {
    var s = try State.initWithAlloc(testing.allocator);
    defer s.deinit();

    s.openLibs();

    try s.doString(
        \\local t = {}
        \\for i = 1, 500 do
        \\  t[i] = "item " .. i
        \\end
        \\result = #t
    );

    _ = s.getGlobal("result");
    try testing.expectEqual(500, s.toInteger(-1));
}

test "Lua: Stack Manipulation (push, pop, top, rotate, copy, insert, remove, replace, absIndex)" {
    var s = try State.init();
    defer s.deinit();

    try testing.expectEqual(0, s.getTop());

    s.pushInteger(10);
    s.pushInteger(20);
    s.pushInteger(30);
    try testing.expectEqual(3, s.getTop());

    try testing.expectEqual(30, s.toInteger(-1));
    try testing.expectEqual(20, s.toInteger(-2));
    try testing.expectEqual(10, s.toInteger(-3));

    try testing.expectEqual(3, s.absIndex(-1));
    try testing.expectEqual(2, s.absIndex(-2));
    try testing.expectEqual(1, s.absIndex(-3));

    // Test pushValue
    s.pushValue(1); // pushes copy of 10
    try testing.expectEqual(4, s.getTop());
    try testing.expectEqual(10, s.toInteger(-1));
    s.pop(1);

    // Test rotate: stack is [10, 20, 30]. Rotate from 1 by 1 -> [30, 10, 20]
    s.rotate(1, 1);
    try testing.expectEqual(30, s.toInteger(1));
    try testing.expectEqual(10, s.toInteger(2));
    try testing.expectEqual(20, s.toInteger(3));

    // Test insert: insert 40 at index 2 -> [30, 40, 10, 20]
    s.pushInteger(40);
    s.insert(2);
    try testing.expectEqual(4, s.getTop());
    try testing.expectEqual(40, s.toInteger(2));

    // Test remove: remove index 2 -> [30, 10, 20]
    s.remove(2);
    try testing.expectEqual(3, s.getTop());
    try testing.expectEqual(10, s.toInteger(2));

    // Test replace: replace index 1 with 99
    s.pushInteger(99);
    s.replace(1);
    try testing.expectEqual(3, s.getTop());
    try testing.expectEqual(99, s.toInteger(1));

    // Test setTop
    s.setTop(1);
    try testing.expectEqual(1, s.getTop());
    try testing.expectEqual(99, s.toInteger(1));

    s.setTop(0);
    try testing.expectEqual(0, s.getTop());
}

test "Lua: Check Stack and xMove" {
    var s1 = try State.init();
    defer s1.deinit();
    var s2 = try State.init();
    defer s2.deinit();

    try testing.expect(s1.checkStack(100));

    s1.pushString("transfer");
    s1.pushInteger(777);
    s1.xMove(&s2, 2);

    try testing.expectEqual(0, s1.getTop());
    try testing.expectEqual(2, s2.getTop());
    try testing.expectEqualStrings("transfer", s2.toString(1).?);
    try testing.expectEqual(777, s2.toInteger(2));
}

test "Lua: Type Inspection and Type Names" {
    var s = try State.init();
    defer s.deinit();

    s.pushNil();
    s.pushBoolean(true);
    s.pushInteger(123);
    s.pushNumber(3.14);
    s.pushString("str");
    s.newTable();
    s.pushLightUserdata(null);

    try testing.expect(s.isNil(1));
    try testing.expectEqual(.nil, s.getType(1));

    try testing.expect(s.isBoolean(2));
    try testing.expectEqual(.boolean, s.getType(2));

    try testing.expect(s.isInteger(3));
    try testing.expect(s.isNumber(3));
    try testing.expectEqual(.number, s.getType(3));

    try testing.expect(s.isNumber(4));
    try testing.expect(!s.isInteger(4));

    try testing.expect(s.isString(5));
    try testing.expectEqual(.string, s.getType(5));

    try testing.expect(s.isTable(6));
    try testing.expectEqual(.table, s.getType(6));

    try testing.expect(s.isLightUserdata(7));
    try testing.expectEqual(.lightuserdata, s.getType(7));

    // Invalid index
    try testing.expect(s.isNone(100));
    try testing.expect(s.isNoneOrNil(100));
    try testing.expect(s.isNoneOrNil(1));
    try testing.expect(!s.isNoneOrNil(2));

    // Type names
    try testing.expectEqualStrings("nil", s.typeName(.nil));
    try testing.expectEqualStrings("boolean", s.typeName(.boolean));
    try testing.expectEqualStrings("number", s.typeName(.number));
    try testing.expectEqualStrings("string", s.typeName(.string));
    try testing.expectEqualStrings("table", s.typeName(.table));
    try testing.expectEqualStrings("function", s.typeName(.function));
    try testing.expectEqualStrings("userdata", s.typeName(.userdata));
    try testing.expectEqualStrings("thread", s.typeName(.thread));

    try testing.expectEqualStrings("string", s.typeOf(5));
}

test "Lua: Value Conversions and X-variants" {
    var s = try State.init();
    defer s.deinit();

    s.pushInteger(12345);
    try testing.expectEqual(12345, s.toInteger(-1));
    try testing.expectEqual(12345, s.toIntegerX(-1).?);

    s.pushNumber(12.5);
    try testing.expectEqual(12.5, s.toNumber(-1));
    try testing.expectEqual(12.5, s.toNumberX(-1).?);

    s.pushBoolean(true);
    try testing.expectEqual(true, s.toBoolean(-1));

    s.pushString("not a number");
    try testing.expect(s.toIntegerX(-1) == null);
    try testing.expect(s.toNumberX(-1) == null);
    try testing.expectEqualStrings("not a number", s.toString(-1).?);

    // Test rawLen and lenL
    s.pushString("length_test");
    try testing.expectEqual(11, s.rawLen(-1));
    try testing.expectEqual(11, s.lenL(-1));

    s.len(-1);
    try testing.expectEqual(11, s.toInteger(-1));
}

test "Lua: Generic push, to, and check" {
    var s = try State.init();
    defer s.deinit();

    // Integers
    s.push(@as(u8, 255));
    try testing.expectEqual(255, s.check(u8, -1));
    try testing.expectEqual(255, s.to(u8, -1).?);

    s.push(@as(i64, -987654321));
    try testing.expectEqual(-987654321, s.check(i64, -1));

    // Floats
    s.push(@as(f32, 2.5));
    try testing.expectEqual(2.5, s.check(f32, -1));

    // Booleans
    s.push(true);
    try testing.expectEqual(true, s.check(bool, -1));

    // Strings
    s.push("zig string");
    try testing.expectEqualStrings("zig string", s.check([]const u8, -1));

    // Optionals
    const opt_val: ?i32 = 42;
    const opt_null: ?i32 = null;
    s.push(opt_val);
    try testing.expectEqual(42, s.check(?i32, -1).?);
    s.push(opt_null);
    try testing.expect(s.to(?i32, -1) == null);
    try testing.expect(s.isNil(-1));

    // Enums
    const Color = enum { red, green, blue };
    s.push(Color.green);
    try testing.expectEqual(Color.green, s.check(Color, -1));
    try testing.expectEqual(Color.green, s.to(Color, -1).?);

    // Structs
    const Point = struct { x: i32, y: i32 };
    s.push(Point{ .x = 10, .y = 20 });
    try testing.expect(s.isTable(-1));
    _ = s.getField(-1, "x");
    try testing.expectEqual(10, s.toInteger(-1));
    s.pop(1);
    _ = s.getField(-1, "y");
    try testing.expectEqual(20, s.toInteger(-1));
    s.pop(1);

    // Tuples
    s.push(.{ @as(i32, 100), "two" });
    try testing.expect(s.isTable(-1));
    _ = s.rawGetI(-1, 1);
    try testing.expectEqual(100, s.toInteger(-1));
    s.pop(1);
    _ = s.rawGetI(-1, 2);
    try testing.expectEqualStrings("two", s.toString(-1).?);
    s.pop(1);
}

test "Lua: Table Operations (fields, integers, raw get/set, iteration)" {
    var s = try State.init();
    defer s.deinit();

    s.newTable();

    // setField & getField
    s.pushString("admin");
    s.setField(-2, "role");

    try testing.expectEqual(.string, s.getField(-1, "role"));
    try testing.expectEqualStrings("admin", s.toString(-1).?);
    s.pop(1);

    // setI & getI
    s.pushString("first element");
    s.setI(-2, 1);

    try testing.expectEqual(.string, s.getI(-1, 1));
    try testing.expectEqualStrings("first element", s.toString(-1).?);
    s.pop(1);

    // rawSet & rawGet
    s.pushString("key");
    s.pushString("value");
    s.rawSet(-3);

    s.pushString("key");
    try testing.expectEqual(.string, s.rawGet(-2));
    try testing.expectEqualStrings("value", s.toString(-1).?);
    s.pop(1);

    // rawSetI & rawGetI
    s.pushInteger(999);
    s.rawSetI(-2, 42);

    try testing.expectEqual(.number, s.rawGetI(-1, 42));
    try testing.expectEqual(999, s.toInteger(-1));
    s.pop(1);

    // rawSetP & rawGetP
    const dummy_val: usize = 1234;
    const dummy_ptr: *const anyopaque = &dummy_val;
    s.pushInteger(7777);
    s.rawSetP(-2, dummy_ptr);

    try testing.expectEqual(.number, s.rawGetP(-1, dummy_ptr));
    try testing.expectEqual(7777, s.toInteger(-1));
    s.pop(1);

    // Test next iteration
    var count: usize = 0;
    s.pushNil(); // start key
    while (s.next(-2)) {
        count += 1;
        s.pop(1); // pop value, keep key for next()
    }
    try testing.expect(count >= 4);

    // Test getSubTable
    try testing.expect(s.getSubTable(-1, "sub") == false); // created new
    s.pushInteger(123);
    s.setField(-2, "val");
    s.pop(1);

    try testing.expect(s.getSubTable(-1, "sub") == true); // already existed
    _ = s.getField(-1, "val");
    try testing.expectEqual(123, s.toInteger(-1));
    s.pop(2);
}

test "Lua: Globals and Registration" {
    var s = try State.init();
    defer s.deinit();

    s.pushInteger(1234);
    s.setGlobal("my_global");

    try testing.expectEqual(.number, s.getGlobal("my_global"));
    try testing.expectEqual(1234, s.toInteger(-1));
    s.pop(1);

    s.pushGlobalTable();
    try testing.expect(s.isTable(-1));
    _ = s.getField(-1, "my_global");
    try testing.expectEqual(1234, s.toInteger(-1));
    s.pop(2);
}

test "Lua: Metatables and Userdata" {
    var s = try State.init();
    defer s.deinit();

    const Vector2 = struct {
        x: f64,
        y: f64,
    };

    // Create metatable "Vector2MT"
    try testing.expect(s.newMetatable("Vector2MT"));
    try testing.expect(!s.newMetatable("Vector2MT")); // already created

    // Create userdata
    const udata = s.createUserdata(Vector2, .{ .x = 3.0, .y = 4.0 }, "Vector2MT");
    try testing.expectEqual(3.0, udata.x);
    try testing.expectEqual(4.0, udata.y);

    // Check userdata
    const checked = s.checkUserdata(Vector2, -1, "Vector2MT");
    try testing.expectEqual(3.0, checked.x);
    try testing.expectEqual(4.0, checked.y);

    // Test userdata
    const tested = s.testUserdata(Vector2, -1, "Vector2MT");
    try testing.expect(tested != null);
    try testing.expectEqual(3.0, tested.?.x);

    const tested_bad = s.testUserdata(Vector2, -1, "NonExistentMT");
    try testing.expect(tested_bad == null);

    // User values
    s.pushString("extra_info");
    try testing.expect(s.setUserValue(-2, 1));
    try testing.expectEqual(.string, s.getUserValue(-1, 1));
    try testing.expectEqualStrings("extra_info", s.toString(-1).?);
    s.pop(1);

    // Get metatable
    try testing.expect(s.getMetatable(-1));
    try testing.expect(s.isTable(-1));
    s.pop(2);
}

test "Lua: Comparisons and Arithmetic" {
    var s = try State.init();
    defer s.deinit();

    s.pushInteger(10);
    s.pushInteger(3);

    // Arithmetic
    s.pushValue(1);
    s.pushValue(2);
    s.arith(.add);
    try testing.expectEqual(13, s.toInteger(-1));
    s.pop(1);

    s.pushValue(1);
    s.pushValue(2);
    s.arith(.sub);
    try testing.expectEqual(7, s.toInteger(-1));
    s.pop(1);

    s.pushValue(1);
    s.pushValue(2);
    s.arith(.mul);
    try testing.expectEqual(30, s.toInteger(-1));
    s.pop(1);

    s.pushValue(1);
    s.pushValue(2);
    s.arith(.idiv);
    try testing.expectEqual(3, s.toInteger(-1));
    s.pop(1);

    s.pushValue(1);
    s.pushValue(2);
    s.arith(.mod);
    try testing.expectEqual(1, s.toInteger(-1));
    s.pop(1);

    // Unary minus
    s.pushValue(1);
    s.arith(.unm);
    try testing.expectEqual(-10, s.toInteger(-1));
    s.pop(1);

    // Comparisons
    try testing.expect(!s.equal(1, 2));
    try testing.expect(!s.lessThan(1, 2));
    try testing.expect(s.lessThan(2, 1));
    try testing.expect(s.lessOrEqual(2, 1));
    try testing.expect(s.rawEqual(1, 1));
}

test "Lua: Automatic Zig Function Wrapping" {
    var s = try State.init();
    defer s.deinit();

    const TestFunctions = struct {
        fn add(a: i64, b: i64) i64 {
            return a + b;
        }

        fn greet(name: []const u8) []const u8 {
            _ = name;
            return "hello from zig";
        }

        fn div(a: f64, b: f64) !f64 {
            if (b == 0) return error.DivisionByZero;
            return a / b;
        }

        fn minMax(a: i32, b: i32) struct { i32, i32 } {
            if (a < b) return .{ a, b } else return .{ b, a };
        }
    };

    s.registerFunction("zig_add", TestFunctions.add);
    s.registerFunction("zig_greet", TestFunctions.greet);
    s.registerFunction("zig_div", TestFunctions.div);
    s.registerFunction("zig_min_max", TestFunctions.minMax);

    try s.doString("res_add = zig_add(20, 22)");
    _ = s.getGlobal("res_add");
    try testing.expectEqual(42, s.toInteger(-1));
    s.pop(1);

    try s.doString("res_greet = zig_greet('lua')");
    _ = s.getGlobal("res_greet");
    try testing.expectEqualStrings("hello from zig", s.toString(-1).?);
    s.pop(1);

    try s.doString("res_div = zig_div(10, 2)");
    _ = s.getGlobal("res_div");
    try testing.expectEqual(5.0, s.toNumber(-1));
    s.pop(1);

    const err_res = s.doString("zig_div(10, 0)");
    try testing.expectError(error.RuntimeError, err_res);
    try testing.expect(std.mem.indexOf(u8, s.getErrorMessage().?, "DivisionByZero") != null);
    s.pop(1);

    try s.doString("min_v, max_v = zig_min_max(50, 10)");
    _ = s.getGlobal("min_v");
    try testing.expectEqual(10, s.toInteger(-1));
    s.pop(1);
    _ = s.getGlobal("max_v");
    try testing.expectEqual(50, s.toInteger(-1));
    s.pop(1);
}

test "Lua: Code Execution and Bytecode Dumping" {
    var s = try State.init();
    defer s.deinit();

    const code =
        \\function compute(x)
        \\  return x * 2 + 1
        \\end
    ;

    try s.loadBuffer(code, "compute_chunk");
    try s.pcall(0, 0, 0);

    _ = s.getGlobal("compute");
    s.pushInteger(20);
    s.call(1, 1);
    try testing.expectEqual(41, s.toInteger(-1));
    s.pop(1);

    // Dump bytecode
    _ = s.getGlobal("compute");
    const bytecode = try s.dumpBytecode(testing.allocator, false);
    defer testing.allocator.free(bytecode);
    s.pop(1);

    // Load dumped bytecode in fresh state
    var s2 = try State.init();
    defer s2.deinit();

    try s2.loadBuffer(bytecode, "dumped_chunk");
    s2.pushInteger(50);
    s2.call(1, 1);
    try testing.expectEqual(101, s2.toInteger(-1));
}

test "Lua: Coroutines and Threads" {
    var s = try State.init();
    defer s.deinit();
    s.openLibs();

    var co = try s.newThread();

    const co_script =
        \\function co_func(a, b)
        \\  coroutine.yield(a + b)
        \\  return a * b
        \\end
    ;

    try s.doString(co_script);
    _ = s.getGlobal("co_func");
    s.xMove(&co, 1);

    co.pushInteger(10);
    co.pushInteger(20);

    var nres: c_int = 0;
    const status1 = try co.resumeThread(null, 2, &nres);
    try testing.expectEqual(.yield, status1);
    try testing.expectEqual(1, nres);
    try testing.expectEqual(30, co.toInteger(-1));
    co.pop(1);

    const status2 = try co.resumeThread(null, 0, &nres);
    try testing.expectEqual(.ok, status2);
    try testing.expectEqual(1, nres);
    try testing.expectEqual(200, co.toInteger(-1));
}

test "Lua: Garbage Collection Controls" {
    var s = try State.init();
    defer s.deinit();

    try testing.expect(s.gcIsRunning());

    s.gcStop();
    try testing.expect(!s.gcIsRunning());

    s.gcRestart();
    try testing.expect(s.gcIsRunning());

    s.gcCollect();
    const count = s.gcCount();
    try testing.expect(count > 0);
    _ = s.gcCountBytes();
    _ = s.gcStep(0);
    s.gcGen(0, 0);
    s.gcInc(0, 0, 0);
}

test "Lua: Registry References" {
    var s = try State.init();
    defer s.deinit();

    s.pushString("referenced_string");
    const r = s.refRegistry();
    try testing.expect(r != lua.NOREF);
    try testing.expect(r != lua.REFNIL);

    try testing.expectEqual(.string, s.getRegistry(r));
    try testing.expectEqualStrings("referenced_string", s.toString(-1).?);
    s.pop(1);

    s.unrefRegistry(r);
}

test "Lua: Auxiliary Check Option and Helpers" {
    var s = try State.init();
    defer s.deinit();

    s.pushString("two");
    const options = [_][:0]const u8{ "zero", "one", "two", "three" };
    const opt_idx = s.checkOption(-1, null, &options);
    try testing.expectEqual(2, opt_idx);

    s.pushInteger(42);
    try testing.expectEqual(42, s.optInteger(-1, 0));
    try testing.expectEqual(100, s.optInteger(99, 100)); // index 99 is none, returns default
    try testing.expectEqual(50, s.optNumber(99, 50.0));
    try testing.expectEqualStrings("default", s.optString(99, "default").?);
}

test "Lua: String and Number Utilities" {
    var s = try State.init();
    defer s.deinit();

    // Concat
    s.pushString("foo");
    s.pushString("bar");
    s.pushString("baz");
    s.concat(3);
    try testing.expectEqualStrings("foobarbaz", s.toString(-1).?);
    s.pop(1);

    // stringToNumber
    const len_parsed = s.stringToNumber("12345");
    try testing.expect(len_parsed > 0);
    try testing.expectEqual(12345, s.toInteger(-1));
    s.pop(1);

    // gsub
    const substituted = s.gsub("hello world world", "world", "zig");
    try testing.expectEqualStrings("hello zig zig", substituted);
    s.pop(1);
}

test "Lua: C Closures and Upvalues" {
    var s = try State.init();
    defer s.deinit();

    const ClosureHelper = struct {
        fn counter(L: ?*c.lua_State) callconv(.c) c_int {
            var state = State{ .L = L.? };
            const current = state.toInteger(State.upvalueIndex(1));
            const next_val = current + 1;
            state.pushInteger(next_val);
            state.copy(-1, State.upvalueIndex(1));
            state.pop(1);
            state.pushInteger(next_val);
            return 1;
        }
    };

    s.pushInteger(0); // initial upvalue
    s.pushCClosure(ClosureHelper.counter, 1);
    s.setGlobal("counter");

    try s.doString("c1 = counter(); c2 = counter(); c3 = counter()");
    _ = s.getGlobal("c3");
    try testing.expectEqual(3, s.toInteger(-1));
}

test "Lua: Userdata with Metamethods and Index Table" {
    var s = try State.init();
    defer s.deinit();

    const Player = struct {
        const Self = @This();

        name_buf: [32]u8,
        name_len: usize,
        score: i64,

        fn getScore(state: *State, player: *Self) i64 {
            _ = state;
            return player.score;
        }

        fn addScore(state: *State, player: *Self, amount: i64) void {
            _ = state;
            player.score += amount;
        }

        fn getName(state: *State, player: *Self) []const u8 {
            _ = state;
            return player.name_buf[0..player.name_len];
        }
    };

    // 1. Create Metatable "PlayerMT"
    _ = s.newMetatable("PlayerMT");

    // 2. Create methods table
    s.newTable();
    s.pushFunction(Player.getScore);
    s.setField(-2, "getScore");
    s.pushFunction(Player.addScore);
    s.setField(-2, "addScore");
    s.pushFunction(Player.getName);
    s.setField(-2, "getName");

    // Set methods table as __index on PlayerMT
    s.setField(-2, "__index");

    s.pop(1); // pop PlayerMT

    // 3. Create Player instance
    var name_storage: [32]u8 = undefined;
    const initial_name = "PlayerOne";
    @memcpy(name_storage[0..initial_name.len], initial_name);

    _ = s.createUserdata(Player, .{
        .name_buf = name_storage,
        .name_len = initial_name.len,
        .score = 100,
    }, "PlayerMT");
    s.setGlobal("player");

    // 4. Run Lua methods on Player userdata
    try s.doString(
        \\name = player:getName()
        \\player:addScore(50)
        \\score = player:getScore()
    );

    _ = s.getGlobal("name");
    try testing.expectEqualStrings("PlayerOne", s.toString(-1).?);
    s.pop(1);

    _ = s.getGlobal("score");
    try testing.expectEqual(150, s.toInteger(-1));
    s.pop(1);
}

test "Lua: Bitwise and Arithmetic Comprehensive" {
    var s = try State.init();
    defer s.deinit();

    s.pushInteger(0b1100);
    s.pushInteger(0b1010);

    // Bitwise AND
    s.pushValue(1);
    s.pushValue(2);
    s.arith(.band);
    try testing.expectEqual(0b1000, s.toInteger(-1));
    s.pop(1);

    // Bitwise OR
    s.pushValue(1);
    s.pushValue(2);
    s.arith(.bor);
    try testing.expectEqual(0b1110, s.toInteger(-1));
    s.pop(1);

    // Bitwise XOR
    s.pushValue(1);
    s.pushValue(2);
    s.arith(.bxor);
    try testing.expectEqual(0b0110, s.toInteger(-1));
    s.pop(1);

    // Bitwise SHL
    s.pushValue(1);
    s.pushInteger(2);
    s.arith(.shl);
    try testing.expectEqual(0b110000, s.toInteger(-1));
    s.pop(1);

    // Bitwise SHR
    s.pushValue(1);
    s.pushInteger(2);
    s.arith(.shr);
    try testing.expectEqual(0b0011, s.toInteger(-1));
    s.pop(1);

    // Bitwise NOT
    s.pushInteger(0);
    s.arith(.bnot);
    try testing.expectEqual(-1, s.toInteger(-1));
    s.pop(1);
}

test "Lua: Struct with Enum Field (e.g. License)" {
    var s = try State.init();
    defer s.deinit();

    const License = enum {
        GPL,
        BSD,
        MIT,
        Apache2,
    };

    const PackageInfo = struct {
        name: []const u8,
        version: []const u8,
        license: License,
    };

    // 1. Push Zig struct with enum to Lua
    const info = PackageInfo{
        .name = "htop",
        .version = "3.2.2",
        .license = .GPL,
    };
    s.push(info);
    s.setGlobal("pkg_info");

    // 2. Access in Lua: license is the string "GPL"
    try s.doString(
        \\is_gpl = (pkg_info.license == "GPL")
        \\pkg_info.license = "BSD"
    );

    _ = s.getGlobal("is_gpl");
    try testing.expect(s.toBoolean(-1));
    s.pop(1);

    // 3. Read back from Lua table into Zig struct
    _ = s.getGlobal("pkg_info");
    const updated = s.check(PackageInfo, -1);
    s.pop(1);

    try testing.expectEqualStrings("htop", updated.name);
    try testing.expectEqualStrings("3.2.2", updated.version);
    try testing.expectEqual(License.BSD, updated.license);
}
