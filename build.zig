const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const t = target.result;

    const upstream = b.dependency("upstream", .{});

    const translate_c = b.addTranslateC(.{
        .root_source_file = b.path("src/c.h"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    translate_c.addIncludePath(upstream.path("."));

    const lib = b.addLibrary(.{
        .name = "lua",
        .root_module = b.createModule(.{
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    switch (t.os.tag) {
        .linux => lib.root_module.addCMacro("LUA_USE_LINUX", ""),
        .macos => lib.root_module.addCMacro("LUA_USE_MACOS", ""),
        .windows => lib.root_module.addCMacro("LUA_USE_WINDOWS", ""),
        else => lib.root_module.addCMacro("LUA_USE_POSIX", ""),
    }
    lib.root_module.addCSourceFiles(.{
        .root = upstream.path("."),
        .files = &lua_core_src,
        .flags = &.{ "-fno-stack-protector", "-fno-common" },
    });
    lib.root_module.addCSourceFiles(.{
        .root = upstream.path("."),
        .files = &lua_aux_src,
        .flags = &.{ "-fno-stack-protector", "-fno-common" },
    });
    lib.root_module.addCSourceFiles(.{
        .root = upstream.path("."),
        .files = &lua_lib_src,
        .flags = &.{ "-fno-stack-protector", "-fno-common" },
    });
    inline for (&lua_includes) |header| {
        lib.installHeader(upstream.path(header), header);
    }
    b.installArtifact(lib);

    const mod = b.addModule("lua", .{
        .root_source_file = b.path("src/lua.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "c", .module = translate_c.createModule() },
        },
    });
    mod.linkLibrary(lib);

    const mod_tests = b.addTest(.{
        .root_module = mod,
    });

    const run_mod_tests = b.addRunArtifact(mod_tests);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_mod_tests.step);
}

const lua_includes = [_][]const u8{
    "lua.h",
    "luaconf.h",
    "lualib.h",
    "lauxlib.h",
};

const lua_core_src = [_][]const u8{
    "lapi.c",
    "lcode.c",
    "lctype.c",
    "ldebug.c",
    "ldo.c",
    "ldump.c",
    "lfunc.c",
    "lgc.c",
    "llex.c",
    "lmem.c",
    "lobject.c",
    "lopcodes.c",
    "lparser.c",
    "lstate.c",
    "lstring.c",
    "ltable.c",
    "ltm.c",
    "lundump.c",
    "lvm.c",
    "lzio.c",
    "ltests.c",
};

const lua_aux_src = [_][]const u8{
    "lauxlib.c",
};

const lua_lib_src = [_][]const u8{
    "lbaselib.c",
    "ldblib.c",
    "liolib.c",
    "lmathlib.c",
    "loslib.c",
    "ltablib.c",
    "lstrlib.c",
    "lutf8lib.c",
    "loadlib.c",
    "lcorolib.c",
    "linit.c",
};
