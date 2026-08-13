const std = @import("std");
const lua = @import("../lua.zig");
const testing = std.testing;

/// Initialize the ZigRoot Lua base package classes per RFC Specification
fn initZigRootEnvironment(s: *lua.State) !void {
    s.openLibs();

    const runtime_bootstrap =
        \\BasePackage = {}
        \\BasePackage.__index = BasePackage
        \\
        \\function BasePackage:new(name, pkg_type)
        \\    local o = {
        \\        name = name,
        \\        package_type = pkg_type or "generic",
        \\        version = "",
        \\        source = "",
        \\        depends_on = {},
        \\        host_depends_on = {},
        \\        conf_opts = {},
        \\        conf_env = {},
        \\        make_env = {},
        \\        permissions = {},
        \\        hooks = {
        \\            post_patch = {},
        \\            pre_configure = {},
        \\            post_configure = {},
        \\            pre_build = {},
        \\            post_build = {},
        \\            pre_install = {},
        \\            post_install = {},
        \\        }
        \\    }
        \\    setmetatable(o, self)
        \\    return o
        \\end
        \\
        \\function BasePackage:add_conditional_dep(config_key, dep_name, opt_true, opt_false)
        \\    if CONFIG and CONFIG[config_key] then
        \\        if dep_name then table.insert(self.depends_on, dep_name) end
        \\        if opt_true then table.insert(self.conf_opts, opt_true) end
        \\    else
        \\        if opt_false then table.insert(self.conf_opts, opt_false) end
        \\    end
        \\end
        \\
        \\AutotoolsPackage = setmetatable({}, {__index = BasePackage})
        \\AutotoolsPackage.__index = AutotoolsPackage
        \\function AutotoolsPackage:new(name)
        \\    return BasePackage.new(self, name, "autotools")
        \\end
        \\
        \\CMakePackage = setmetatable({}, {__index = BasePackage})
        \\CMakePackage.__index = CMakePackage
        \\function CMakePackage:new(name)
        \\    return BasePackage.new(self, name, "cmake")
        \\end
        \\
        \\MesonPackage = setmetatable({}, {__index = BasePackage})
        \\MesonPackage.__index = MesonPackage
        \\function MesonPackage:new(name)
        \\    return BasePackage.new(self, name, "meson")
        \\end
        \\
        \\KconfigPackage = setmetatable({}, {__index = BasePackage})
        \\KconfigPackage.__index = KconfigPackage
        \\function KconfigPackage:new(name)
        \\    return BasePackage.new(self, name, "kconfig")
        \\end
        \\
        \\GenericPackage = setmetatable({}, {__index = BasePackage})
        \\GenericPackage.__index = GenericPackage
        \\function GenericPackage:new(name)
        \\    return BasePackage.new(self, name, "generic")
        \\end
        \\
        \\PythonPackage = setmetatable({}, {__index = BasePackage})
        \\PythonPackage.__index = PythonPackage
        \\function PythonPackage:new(name)
        \\    return BasePackage.new(self, name, "python")
        \\end
        \\
        \\GoPackage = setmetatable({}, {__index = BasePackage})
        \\GoPackage.__index = GoPackage
        \\function GoPackage:new(name)
        \\    return BasePackage.new(self, name, "golang")
        \\end
        \\
        \\CargoPackage = setmetatable({}, {__index = BasePackage})
        \\CargoPackage.__index = CargoPackage
        \\function CargoPackage:new(name)
        \\    return BasePackage.new(self, name, "cargo")
        \\end
    ;

    try s.doString(runtime_bootstrap);
}

const MockContext = struct {
    last_exec_cmd: ?[]const u8 = null,
    last_exec_arg: ?[]const u8 = null,
    last_make_target: ?[]const u8 = null,
    last_fs_replace_file: ?[]const u8 = null,
    last_fs_replace_search: ?[]const u8 = null,
    last_fs_replace_replacement: ?[]const u8 = null,
};

fn injectContext(s: *lua.State, mock: *MockContext, staging_dir: [:0]const u8) void {
    s.newTable();

    // ctx.dirs
    s.newTable();
    s.pushString("/build/work/pkg");
    s.setField(-2, "work");
    s.pushString("/build/target");
    s.setField(-2, "target");
    s.pushString(staging_dir);
    s.setField(-2, "staging");
    s.pushString("/build/host");
    s.setField(-2, "host");
    s.setField(-2, "dirs");

    s.pushBoolean(false);
    s.setField(-2, "is_host");
    s.pushInteger(8);
    s.setField(-2, "cpu_count");

    // ctx.fs
    s.newTable();
    const FsHelper = struct {
        fn replaceInFile(L: ?*lua.c.lua_State) callconv(.c) c_int {
            var state = lua.State{ .L = L.? };
            const m: *MockContext = @ptrCast(@alignCast(state.toUserdata(lua.State.upvalueIndex(1)).?));
            m.last_fs_replace_file = state.checkString(2);
            m.last_fs_replace_search = state.checkString(3);
            m.last_fs_replace_replacement = state.checkString(4);
            return 0;
        }
    };
    s.pushLightUserdata(mock);
    s.pushCClosure(FsHelper.replaceInFile, 1);
    s.setField(-2, "replace_in_file");
    s.setField(-2, "fs");

    // ctx:exec
    const ExecHelper = struct {
        fn exec(L: ?*lua.c.lua_State) callconv(.c) c_int {
            var state = lua.State{ .L = L.? };
            const m: *MockContext = @ptrCast(@alignCast(state.toUserdata(lua.State.upvalueIndex(1)).?));
            m.last_exec_cmd = state.checkString(2);
            if (state.isTable(3)) {
                _ = state.rawGetI(3, 1);
                m.last_exec_arg = state.toString(-1);
                state.pop(1);
            }
            return 0;
        }
    };
    s.pushLightUserdata(mock);
    s.pushCClosure(ExecHelper.exec, 1);
    s.setField(-2, "exec");

    // ctx:make
    const MakeHelper = struct {
        fn make(L: ?*lua.c.lua_State) callconv(.c) c_int {
            var state = lua.State{ .L = L.? };
            const m: *MockContext = @ptrCast(@alignCast(state.toUserdata(lua.State.upvalueIndex(1)).?));
            if (state.isTable(2)) {
                _ = state.rawGetI(2, 1);
                m.last_make_target = state.toString(-1);
                state.pop(1);
            }
            return 0;
        }
    };
    s.pushLightUserdata(mock);
    s.pushCClosure(MakeHelper.make, 1);
    s.setField(-2, "make");

    s.setGlobal("ctx");
}

test "ZigRoot: Base package classes instantiation" {
    var s = try lua.State.initWithAlloc(testing.allocator);
    defer s.deinit();

    try initZigRootEnvironment(&s);

    try s.doString(
        \\p_auto = AutotoolsPackage:new("libcurl")
        \\p_cmake = CMakePackage:new("jsoncpp")
        \\p_meson = MesonPackage:new("systemd")
        \\p_kconfig = KconfigPackage:new("busybox")
        \\p_generic = GenericPackage:new("skeleton")
        \\p_py = PythonPackage:new("flask")
        \\p_go = GoPackage:new("containerd")
        \\p_cargo = CargoPackage:new("ripgrep")
    );

    // Autotools
    _ = s.getGlobal("p_auto");
    _ = s.getField(-1, "name");
    try testing.expectEqualStrings("libcurl", s.toString(-1).?);
    s.pop(1);
    _ = s.getField(-1, "package_type");
    try testing.expectEqualStrings("autotools", s.toString(-1).?);
    s.pop(2);

    // CMake
    _ = s.getGlobal("p_cmake");
    _ = s.getField(-1, "name");
    try testing.expectEqualStrings("jsoncpp", s.toString(-1).?);
    s.pop(1);
    _ = s.getField(-1, "package_type");
    try testing.expectEqualStrings("cmake", s.toString(-1).?);
    s.pop(2);

    // Meson
    _ = s.getGlobal("p_meson");
    _ = s.getField(-1, "name");
    try testing.expectEqualStrings("systemd", s.toString(-1).?);
    s.pop(1);
    _ = s.getField(-1, "package_type");
    try testing.expectEqualStrings("meson", s.toString(-1).?);
    s.pop(2);

    // Kconfig
    _ = s.getGlobal("p_kconfig");
    _ = s.getField(-1, "name");
    try testing.expectEqualStrings("busybox", s.toString(-1).?);
    s.pop(1);
    _ = s.getField(-1, "package_type");
    try testing.expectEqualStrings("kconfig", s.toString(-1).?);
    s.pop(2);

    // Python
    _ = s.getGlobal("p_py");
    _ = s.getField(-1, "name");
    try testing.expectEqualStrings("flask", s.toString(-1).?);
    s.pop(1);
    _ = s.getField(-1, "package_type");
    try testing.expectEqualStrings("python", s.toString(-1).?);
    s.pop(2);

    // Go
    _ = s.getGlobal("p_go");
    _ = s.getField(-1, "name");
    try testing.expectEqualStrings("containerd", s.toString(-1).?);
    s.pop(1);
    _ = s.getField(-1, "package_type");
    try testing.expectEqualStrings("golang", s.toString(-1).?);
    s.pop(2);

    // Cargo
    _ = s.getGlobal("p_cargo");
    _ = s.getField(-1, "name");
    try testing.expectEqualStrings("ripgrep", s.toString(-1).?);
    s.pop(1);
    _ = s.getField(-1, "package_type");
    try testing.expectEqualStrings("cargo", s.toString(-1).?);
    s.pop(2);
}

test "ZigRoot: Standard package properties" {
    var s = try lua.State.initWithAlloc(testing.allocator);
    defer s.deinit();

    try initZigRootEnvironment(&s);

    const script =
        \\local pkg = CMakePackage:new("myapp")
        \\pkg.version = "1.5.0"
        \\pkg.source = "https://example.com/myapp-1.5.0.tar.gz"
        \\pkg.depends_on = { "zlib", "openssl" }
        \\pkg.host_depends_on = { "host-pkgconf" }
        \\pkg.conf_opts = { "-DENABLE_TESTS=OFF", "-DBUILD_SHARED_LIBS=ON" }
        \\pkg.conf_env = { CFLAGS = "-O2", CC = "clang" }
        \\pkg.make_env = { VERBOSE = "1" }
        \\return pkg
    ;

    try s.loadString(script);
    try s.pcall(0, 1, 0);

    try testing.expect(s.isTable(-1));

    // Version
    _ = s.getField(-1, "version");
    try testing.expectEqualStrings("1.5.0", s.toString(-1).?);
    s.pop(1);

    // Source
    _ = s.getField(-1, "source");
    try testing.expectEqualStrings("https://example.com/myapp-1.5.0.tar.gz", s.toString(-1).?);
    s.pop(1);

    // depends_on
    _ = s.getField(-1, "depends_on");
    try testing.expect(s.isTable(-1));
    _ = s.rawGetI(-1, 1);
    try testing.expectEqualStrings("zlib", s.toString(-1).?);
    s.pop(1);
    _ = s.rawGetI(-1, 2);
    try testing.expectEqualStrings("openssl", s.toString(-1).?);
    s.pop(2);

    // host_depends_on
    _ = s.getField(-1, "host_depends_on");
    _ = s.rawGetI(-1, 1);
    try testing.expectEqualStrings("host-pkgconf", s.toString(-1).?);
    s.pop(2);

    // conf_opts
    _ = s.getField(-1, "conf_opts");
    _ = s.rawGetI(-1, 1);
    try testing.expectEqualStrings("-DENABLE_TESTS=OFF", s.toString(-1).?);
    s.pop(1);
    _ = s.rawGetI(-1, 2);
    try testing.expectEqualStrings("-DBUILD_SHARED_LIBS=ON", s.toString(-1).?);
    s.pop(2);

    // conf_env
    _ = s.getField(-1, "conf_env");
    _ = s.getField(-1, "CFLAGS");
    try testing.expectEqualStrings("-O2", s.toString(-1).?);
    s.pop(1);
    _ = s.getField(-1, "CC");
    try testing.expectEqualStrings("clang", s.toString(-1).?);
    s.pop(2);

    // make_env
    _ = s.getField(-1, "make_env");
    _ = s.getField(-1, "VERBOSE");
    try testing.expectEqualStrings("1", s.toString(-1).?);
    s.pop(2);

    s.pop(1);
}

test "ZigRoot: Config injection (htop.lua with NCURSES_WCHAR = true)" {
    var s = try lua.State.initWithAlloc(testing.allocator);
    defer s.deinit();

    try initZigRootEnvironment(&s);

    // Inject CONFIG table from Zig
    s.push(.{
        .BR2_PACKAGE_NCURSES_WCHAR = true,
        .BR2_PACKAGE_NCURSES = true,
    });
    s.setGlobal("CONFIG");

    // Exact translated package/htop/htop.lua from RFC Section 4
    const htop_lua =
        \\local pkg = AutotoolsPackage:new("htop")
        \\
        \\pkg.version = "3.2.2"
        \\pkg.source = "https://github.com/htop-dev/htop/archive/" .. pkg.version .. ".tar.gz"
        \\
        \\pkg.depends_on = { "ncurses" }
        \\
        \\if CONFIG.BR2_PACKAGE_NCURSES_WCHAR then
        \\    table.insert(pkg.conf_opts, "--enable-unicode")
        \\else
        \\    table.insert(pkg.conf_opts, "--disable-unicode")
        \\end
        \\
        \\return pkg
    ;

    try s.loadString(htop_lua);
    try s.pcall(0, 1, 0);

    // Verify package name
    _ = s.getField(-1, "name");
    try testing.expectEqualStrings("htop", s.toString(-1).?);
    s.pop(1);

    // Verify package version
    _ = s.getField(-1, "version");
    try testing.expectEqualStrings("3.2.2", s.toString(-1).?);
    s.pop(1);

    // Verify package source
    _ = s.getField(-1, "source");
    try testing.expectEqualStrings("https://github.com/htop-dev/htop/archive/3.2.2.tar.gz", s.toString(-1).?);
    s.pop(1);

    // Verify dependencies
    _ = s.getField(-1, "depends_on");
    _ = s.rawGetI(-1, 1);
    try testing.expectEqualStrings("ncurses", s.toString(-1).?);
    s.pop(2);

    // Verify conf_opts contains --enable-unicode
    _ = s.getField(-1, "conf_opts");
    try testing.expectEqual(1, s.rawLen(-1));
    _ = s.rawGetI(-1, 1);
    try testing.expectEqualStrings("--enable-unicode", s.toString(-1).?);
    s.pop(2);

    s.pop(1);
}

test "ZigRoot: Config injection (htop.lua with NCURSES_WCHAR = false)" {
    var s = try lua.State.initWithAlloc(testing.allocator);
    defer s.deinit();

    try initZigRootEnvironment(&s);

    // Inject CONFIG with NCURSES_WCHAR = false
    s.push(.{
        .BR2_PACKAGE_NCURSES_WCHAR = false,
    });
    s.setGlobal("CONFIG");

    const htop_lua =
        \\local pkg = AutotoolsPackage:new("htop")
        \\
        \\pkg.version = "3.2.2"
        \\pkg.source = "https://github.com/htop-dev/htop/archive/" .. pkg.version .. ".tar.gz"
        \\
        \\pkg.depends_on = { "ncurses" }
        \\
        \\if CONFIG.BR2_PACKAGE_NCURSES_WCHAR then
        \\    table.insert(pkg.conf_opts, "--enable-unicode")
        \\else
        \\    table.insert(pkg.conf_opts, "--disable-unicode")
        \\end
        \\
        \\return pkg
    ;

    try s.loadString(htop_lua);
    try s.pcall(0, 1, 0);

    // Verify conf_opts contains --disable-unicode
    _ = s.getField(-1, "conf_opts");
    try testing.expectEqual(1, s.rawLen(-1));
    _ = s.rawGetI(-1, 1);
    try testing.expectEqualStrings("--disable-unicode", s.toString(-1).?);
    s.pop(2);

    s.pop(1);
}

test "ZigRoot: Rule 1 - Conditional dependency helper method add_conditional_dep" {
    var s = try lua.State.initWithAlloc(testing.allocator);
    defer s.deinit();

    try initZigRootEnvironment(&s);

    var mock_ctx = MockContext{};
    injectContext(&s, &mock_ctx, "/sysroot/staging");

    // Test with BR2_PACKAGE_OPENSSL = true
    s.push(.{
        .BR2_PACKAGE_OPENSSL = true,
    });
    s.setGlobal("CONFIG");

    const script_enabled =
        \\local pkg = AutotoolsPackage:new("curl")
        \\pkg:add_conditional_dep("BR2_PACKAGE_OPENSSL", "openssl",
        \\    "--with-openssl=" .. ctx.dirs.staging .. "/usr",
        \\    "--without-openssl"
        \\)
        \\return pkg
    ;

    try s.loadString(script_enabled);
    try s.pcall(0, 1, 0);

    _ = s.getField(-1, "depends_on");
    _ = s.rawGetI(-1, 1);
    try testing.expectEqualStrings("openssl", s.toString(-1).?);
    s.pop(2);

    _ = s.getField(-1, "conf_opts");
    _ = s.rawGetI(-1, 1);
    try testing.expectEqualStrings("--with-openssl=/sysroot/staging/usr", s.toString(-1).?);
    s.pop(2);

    s.pop(1);

    // Test with BR2_PACKAGE_OPENSSL = false
    s.push(.{
        .BR2_PACKAGE_OPENSSL = false,
    });
    s.setGlobal("CONFIG");

    const script_disabled =
        \\local pkg = AutotoolsPackage:new("curl")
        \\pkg:add_conditional_dep("BR2_PACKAGE_OPENSSL", "openssl",
        \\    "--with-openssl=" .. ctx.dirs.staging .. "/usr",
        \\    "--without-openssl"
        \\)
        \\return pkg
    ;

    try s.loadString(script_disabled);
    try s.pcall(0, 1, 0);

    _ = s.getField(-1, "depends_on");
    try testing.expectEqual(0, s.rawLen(-1));
    s.pop(1);

    _ = s.getField(-1, "conf_opts");
    _ = s.rawGetI(-1, 1);
    try testing.expectEqualStrings("--without-openssl", s.toString(-1).?);
    s.pop(2);

    s.pop(1);
}

test "ZigRoot: Rule 2 - Context injection and Lifecycle Hooks (post_patch with ctx.fs)" {
    var s = try lua.State.initWithAlloc(testing.allocator);
    defer s.deinit();

    try initZigRootEnvironment(&s);

    var mock_ctx = MockContext{};
    injectContext(&s, &mock_ctx, "/opt/staging");

    const script =
        \\local pkg = GenericPackage:new("custom_tool")
        \\
        \\table.insert(pkg.hooks.post_patch, function(ctx)
        \\    ctx.fs:replace_in_file("Makefile", "bad_pattern", "good_pattern")
        \\    ctx:exec("patch", { "-p1", "fix.patch" })
        \\    ctx:make({ "CFLAGS=-O3", "all" })
        \\end)
        \\
        \\return pkg
    ;

    try s.loadString(script);
    try s.pcall(0, 1, 0);

    // Retrieve post_patch hook function
    _ = s.getField(-1, "hooks");
    _ = s.getField(-1, "post_patch");
    _ = s.rawGetI(-1, 1);
    try testing.expect(s.isFunction(-1));

    // Execute the hook function, passing ctx
    _ = s.getGlobal("ctx");
    try s.pcall(1, 0, 0);

    s.pop(2);
    s.pop(1);

    // Verify ctx actions recorded by the hook
    try testing.expectEqualStrings("Makefile", mock_ctx.last_fs_replace_file.?);
    try testing.expectEqualStrings("bad_pattern", mock_ctx.last_fs_replace_search.?);
    try testing.expectEqualStrings("good_pattern", mock_ctx.last_fs_replace_replacement.?);

    try testing.expectEqualStrings("patch", mock_ctx.last_exec_cmd.?);
    try testing.expectEqualStrings("-p1", mock_ctx.last_exec_arg.?);

    try testing.expectEqualStrings("CFLAGS=-O3", mock_ctx.last_make_target.?);
}

test "ZigRoot: Rule 3 - File Permissions (Fakeroot bypass)" {
    var s = try lua.State.initWithAlloc(testing.allocator);
    defer s.deinit();

    try initZigRootEnvironment(&s);

    const script =
        \\local pkg = GenericPackage:new("sudo")
        \\
        \\pkg.permissions = {
        \\    -- { target_path, type, mode, uid, gid }
        \\    { "/usr/bin/foo", "f", 4755, 0, 0 },
        \\    { "/etc/shadow", "f", 600, 0, 0 },
        \\    { "/var/log", "d", 755, 1000, 1000 }
        \\}
        \\
        \\return pkg
    ;

    try s.loadString(script);
    try s.pcall(0, 1, 0);

    _ = s.getField(-1, "permissions");
    try testing.expectEqual(3, s.rawLen(-1));

    // Check entry 1: { "/usr/bin/foo", "f", 4755, 0, 0 }
    _ = s.rawGetI(-1, 1);
    _ = s.rawGetI(-1, 1);
    try testing.expectEqualStrings("/usr/bin/foo", s.toString(-1).?);
    s.pop(1);
    _ = s.rawGetI(-1, 2);
    try testing.expectEqualStrings("f", s.toString(-1).?);
    s.pop(1);
    _ = s.rawGetI(-1, 3);
    try testing.expectEqual(4755, s.toInteger(-1));
    s.pop(1);
    _ = s.rawGetI(-1, 4);
    try testing.expectEqual(0, s.toInteger(-1));
    s.pop(1);
    _ = s.rawGetI(-1, 5);
    try testing.expectEqual(0, s.toInteger(-1));
    s.pop(2);

    // Check entry 3: { "/var/log", "d", 755, 1000, 1000 }
    _ = s.rawGetI(-1, 3);
    _ = s.rawGetI(-1, 1);
    try testing.expectEqualStrings("/var/log", s.toString(-1).?);
    s.pop(1);
    _ = s.rawGetI(-1, 2);
    try testing.expectEqualStrings("d", s.toString(-1).?);
    s.pop(1);
    _ = s.rawGetI(-1, 3);
    try testing.expectEqual(755, s.toInteger(-1));
    s.pop(1);
    _ = s.rawGetI(-1, 4);
    try testing.expectEqual(1000, s.toInteger(-1));
    s.pop(1);
    _ = s.rawGetI(-1, 5);
    try testing.expectEqual(1000, s.toInteger(-1));
    s.pop(2);

    s.pop(2);
}
