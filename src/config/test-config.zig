//
// Reads each test's optional test.toml into a TestConfig, so a mistake in one test's file stops smk
// with a sentence naming the test before it lists or runs anything.
//

const std = @import("std");
const toml_config = @import("toml-config.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Io = std.Io;

//
// The file that holds a test's metadata, in the test's directory.
//
pub const test_config_name = "test.toml";

//
// One test's metadata, as written in its test.toml. Every field is optional, and a test without a
// test.toml gets this struct with every field left out.
//
pub const TestConfig = struct {
    //
    // What the test does, which `smk list` prints under the test's name.
    //
    description: ?[]const u8 = null,
    //
    // What the test expects to happen when it passes.
    //
    expected: ?[]const u8 = null,
};

//
// What read_test_configs found: one config for each test, in the order of the names given, or a
// sentence describing the first problem.
//
pub const ConfigsResult = union(enum) {
    //
    // One config for each test.
    //
    configs: []const TestConfig,
    //
    // The first problem, as a sentence naming the test.
    //
    problem: []const u8,
};

//
// What parse_test_config found: the config, or a sentence describing the problem.
//
pub const ConfigResult = union(enum) {
    //
    // The file was valid.
    //
    config: TestConfig,
    //
    // The problem, as a sentence naming the test.
    //
    problem: []const u8,
};

//
// Reads the test.toml of every test in `test_names`, in the suite at `suite_path`. A test without
// one gets the default TestConfig. Allocates from `arena`, which owns the result.
//
pub fn read_test_configs(
    io: Io,
    arena: Allocator,
    suite_path: []const u8,
    test_names: []const []const u8,
) !ConfigsResult {
    assert(std.fs.path.isAbsolute(suite_path));
    const configs = try arena.alloc(TestConfig, test_names.len);
    for (test_names, configs) |test_name, *config| {
        const config_path = try std.fs.path.join(arena, &.{
            suite_path,
            test_name,
            test_config_name,
        });
        const source = Io.Dir.cwd().readFileAllocOptions(
            io,
            config_path,
            arena,
            .unlimited,
            .of(u8),
            0,
        ) catch |err| switch (err) {
            error.FileNotFound => {
                config.* = .{};
                continue;
            },
            else => return err,
        };
        switch (try parse_test_config(arena, test_name, source)) {
            .config => |valid_config| config.* = valid_config,
            .problem => |message| return .{ .problem = message },
        }
    }
    return .{ .configs = configs };
}

//
// Parses `source`, the text of the test.toml of the test called `test_name`. A field smk does not
// know is a problem, so a misspelt field name is reported rather than ignored. Allocates from
// `arena`, which owns the result.
//
pub fn parse_test_config(
    arena: Allocator,
    test_name: []const u8,
    source: []const u8,
) !ConfigResult {
    assert(test_name.len > 0);
    const file_name = try std.fmt.allocPrint(arena, "{s}/{s}", .{ test_name, test_config_name });
    const config = switch (try toml_config.read(TestConfig, arena, file_name, source)) {
        .value => |value| value,
        .problem => |problem| return .{ .problem = problem },
    };
    return .{ .config = config };
}

test {
    _ = @import("test-config.test.zig");
}
