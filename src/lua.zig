const std = @import("std");
const c = @import("c");

pub const State = @import("lua/State.zig");
pub const Buffer = @import("lua/Buffer.zig");

pub const Integer = c.lua_Integer;
pub const Number = c.lua_Number;
pub const Unsigned = c.lua_Unsigned;
pub const CFunction = c.lua_CFunction;
pub const KFunction = c.lua_KFunction;
pub const KContext = c.lua_KContext;
pub const Alloc = c.lua_Alloc;
pub const Reader = c.lua_Reader;
pub const Writer = c.lua_Writer;
pub const WarnFunction = c.lua_WarnFunction;
pub const Reg = c.luaL_Reg;

pub const MULTRET: c_int = c.LUA_MULTRET;
pub const REGISTRYINDEX: c_int = c.LUA_REGISTRYINDEX;
pub const RIDX_GLOBALS: c.lua_Integer = c.LUA_RIDX_GLOBALS;
pub const RIDX_MAINTHREAD: c.lua_Integer = c.LUA_RIDX_MAINTHREAD;
pub const NOREF: c_int = c.LUA_NOREF;
pub const REFNIL: c_int = c.LUA_REFNIL;

pub const Error = State.Error;
pub const wrap = State.wrap;

pub const Type = enum(c_int) {
    none = c.LUA_TNONE,
    nil = c.LUA_TNIL,
    boolean = c.LUA_TBOOLEAN,
    lightuserdata = c.LUA_TLIGHTUSERDATA,
    number = c.LUA_TNUMBER,
    string = c.LUA_TSTRING,
    table = c.LUA_TTABLE,
    function = c.LUA_TFUNCTION,
    userdata = c.LUA_TUSERDATA,
    thread = c.LUA_TTHREAD,

    pub fn name(self: Type) [:0]const u8 {
        const ptr = c.lua_typename(null, @intFromEnum(self));
        return std.mem.span(ptr);
    }
};

pub const ArithOp = enum(c_int) {
    add = c.LUA_OPADD,
    sub = c.LUA_OPSUB,
    mul = c.LUA_OPMUL,
    mod = c.LUA_OPMOD,
    pow = c.LUA_OPPOW,
    div = c.LUA_OPDIV,
    idiv = c.LUA_OPIDIV,
    band = c.LUA_OPBAND,
    bor = c.LUA_OPBOR,
    bxor = c.LUA_OPBXOR,
    shl = c.LUA_OPSHL,
    shr = c.LUA_OPSHR,
    unm = c.LUA_OPUNM,
    bnot = c.LUA_OPBNOT,
};

pub const CompareOp = enum(c_int) {
    eq = c.LUA_OPEQ,
    lt = c.LUA_OPLT,
    le = c.LUA_OPLE,
};

pub const GcOption = enum(c_int) {
    stop = c.LUA_GCSTOP,
    restart = c.LUA_GCRESTART,
    collect = c.LUA_GCCOLLECT,
    count = c.LUA_GCCOUNT,
    countb = c.LUA_GCCOUNTB,
    step = c.LUA_GCSTEP,
    is_running = c.LUA_GCISRUNNING,
    gen = c.LUA_GCGEN,
    inc = c.LUA_GCINC,
    param = c.LUA_GCPARAM,
};

pub const ThreadStatus = enum(c_int) {
    ok = c.LUA_OK,
    yield = c.LUA_YIELD,
    err_run = c.LUA_ERRRUN,
    err_syntax = c.LUA_ERRSYNTAX,
    err_mem = c.LUA_ERRMEM,
    err_err = c.LUA_ERRERR,
    err_file = c.LUA_ERRFILE,
};

test {
    _ = State;
    _ = Buffer;
    _ = @import("lua/test.zig");
}
