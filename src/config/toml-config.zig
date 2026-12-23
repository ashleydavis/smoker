//
// Reads smk's TOML settings files, smoke.toml and each test's test.toml, into smk's own settings
// structs. The zig-toml package parses the TOML into a table; this file turns the table into a
// struct, refusing a field the struct does not have, so a misspelt name is reported rather than
// ignored, and checking every number fits its field, and names the field in every problem.
//

const std = @import("std");
const toml = @import("toml");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

//
// What read found: the value, or a sentence describing the first problem, naming the file.
//
pub fn ReadResult(comptime T: type) type {
    return union(enum) {
        //
        // The value.
        //
        value: T,
        //
        // The first problem.
        //
        problem: []const u8,
    };
}

//
// Parses `source`, the text of the file `file_name`, into a T: a struct whose fields are whole
// numbers, text, enums, lists and structs of the same kinds, each optional or with a default where
// the file may leave it out. Allocates from `arena`, which owns the result.
//
pub fn read(
    comptime T: type,
    arena: Allocator,
    file_name: []const u8,
    source: []const u8,
) Allocator.Error!ReadResult(T) {
    assert(file_name.len > 0);
    var parser = toml.Parser(toml.Table).init(arena);
    var parsed = parser.parseString(source) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            const position = parser.error_info.?.parse;
            return .{ .problem = try std.fmt.allocPrint(
                arena,
                "{s} is not valid TOML at line {d}, column {d}.",
                .{ file_name, position.line, position.pos },
            ) };
        },
    };
    var decoder: Decoder = .{ .arena = arena, .file_name = file_name };
    const root: toml.Value = .{ .table = &parsed.value };
    const value = decoder.decode_value(T, root, "") catch |err| switch (err) {
        error.Invalid => return .{ .problem = decoder.problem.? },
        error.OutOfMemory => return error.OutOfMemory,
    };
    return .{ .value = value };
}

//
// The errors inside the decoder. Invalid means a problem sentence was recorded.
//
const Error = error{ Invalid, OutOfMemory };

//
// Turns zig-toml's values into values of the types smk's settings use.
//
const Decoder = struct {
    //
    // Where the values are allocated.
    //
    arena: Allocator,
    //
    // The file's name, for problem sentences.
    //
    file_name: []const u8,
    //
    // The first problem found.
    //
    problem: ?[]const u8 = null,

    //
    // Records the problem "<file>: <what>" and returns Invalid.
    //
    fn fail(decoder: *Decoder, comptime format: []const u8, arguments: anytype) Error {
        const what = std.fmt.allocPrint(decoder.arena, format, arguments) catch {
            return error.OutOfMemory;
        };
        decoder.problem = std.fmt.allocPrint(decoder.arena, "{s}: {s}", .{
            decoder.file_name,
            what,
        }) catch return error.OutOfMemory;
        return error.Invalid;
    }

    //
    // Turns `value`, the value at `path`, into a T. `path` names the field, such as `env[0].name`,
    // and is empty for the whole file.
    //
    fn decode_value(
        decoder: *Decoder,
        comptime T: type,
        value: toml.Value,
        path: []const u8,
    ) Error!T {
        switch (@typeInfo(T)) {
            .optional => |optional| {
                return try decoder.decode_value(optional.child, value, path);
            },
            .int => {
                const number = switch (value) {
                    .integer => |integer| integer,
                    else => return decoder.fail("{s} must be a whole number, not {s}.", .{
                        path,
                        kind_name(value),
                    }),
                };
                return std.math.cast(T, number) orelse decoder.fail(
                    "{s} is {d}; it must be from {d} to {d}.",
                    .{ path, number, std.math.minInt(T), std.math.maxInt(T) },
                );
            },
            .@"enum" => {
                const text = switch (value) {
                    .string => |string| string,
                    else => return decoder.fail("{s} must be {s}, not {s}.", .{
                        path,
                        comptime enum_names(T),
                        kind_name(value),
                    }),
                };
                return std.meta.stringToEnum(T, text) orelse decoder.fail(
                    "{s} must be {s}, not \"{s}\".",
                    .{ path, comptime enum_names(T), text },
                );
            },
            .pointer => |pointer| {
                if (pointer.child == u8) {
                    return switch (value) {
                        .string => |string| string,
                        else => decoder.fail("{s} must be text in quotes, not {s}.", .{
                            path,
                            kind_name(value),
                        }),
                    };
                }
                const items = switch (value) {
                    .array => |array| array.items,
                    else => return decoder.fail("{s} must be a list, not {s}.", .{
                        path,
                        kind_name(value),
                    }),
                };
                const values = try decoder.arena.alloc(pointer.child, items.len);
                for (items, values, 0..) |item, *item_value, item_index| {
                    const item_path = try std.fmt.allocPrint(decoder.arena, "{s}[{d}]", .{
                        path,
                        item_index,
                    });
                    item_value.* = try decoder.decode_value(pointer.child, item, item_path);
                }
                return values;
            },
            .@"struct" => |struct_info| {
                const table = switch (value) {
                    .table => |table| table,
                    else => return decoder.fail("{s} must be a table, not {s}.", .{
                        path,
                        kind_name(value),
                    }),
                };
                if (first_unknown_key(T, table)) |key| {
                    const key_path = try field_path(decoder.arena, path, key);
                    return decoder.fail("smk has no setting {s}.", .{key_path});
                }
                var result: T = undefined;
                inline for (struct_info.fields) |field| {
                    const value_path = try field_path(decoder.arena, path, field.name);
                    if (table.get(field.name)) |field_value| {
                        @field(result, field.name) =
                            try decoder.decode_value(field.type, field_value, value_path);
                    } else if (comptime field.defaultValue()) |default| {
                        @field(result, field.name) = default;
                    } else {
                        return decoder.fail("{s} is missing.", .{value_path});
                    }
                }
                return result;
            },
            else => @compileError("smk's settings have no " ++ @typeName(T) ++ " field."),
        }
    }
};

//
// Returns the first key of `table`, in sorted order, that the struct T has no field for, so the
// same file always gives the same problem. Null when every key is a field.
//
fn first_unknown_key(comptime T: type, table: *const toml.Table) ?[]const u8 {
    var first: ?[]const u8 = null;
    var key_iterator = table.keyIterator();
    while (key_iterator.next()) |key| {
        if (is_field_name(T, key.*)) {
            continue;
        }
        if (first == null or std.mem.lessThan(u8, key.*, first.?)) {
            first = key.*;
        }
    }
    return first;
}

//
// Names the kind of `value` for a sentence, such as "a whole number".
//
fn kind_name(value: toml.Value) []const u8 {
    return switch (value) {
        .string => "text",
        .integer => "a whole number",
        .float => "a decimal number",
        .boolean => "true or false",
        .date => "a date",
        .time => "a time",
        .datetime => "a date and time",
        .array => "a list",
        .table => "a table",
    };
}

//
// Joins the values of the enum T into "a or b", for the sentence naming what a field may be.
//
fn enum_names(comptime T: type) []const u8 {
    var names: []const u8 = "";
    for (@typeInfo(T).@"enum".fields, 0..) |field, field_index| {
        const separator = if (field_index == 0) "" else " or ";
        names = names ++ separator ++ "\"" ++ field.name ++ "\"";
    }
    return names;
}

//
// Reports whether the struct T has a field called `name`.
//
fn is_field_name(comptime T: type, name: []const u8) bool {
    inline for (@typeInfo(T).@"struct".fields) |field| {
        if (std.mem.eql(u8, field.name, name)) {
            return true;
        }
    }
    return false;
}

//
// Joins the path of a struct and the name of one of its fields, as `env[0].name`, or gives the
// name alone at the top of the file.
//
fn field_path(arena: Allocator, path: []const u8, name: []const u8) Allocator.Error![]const u8 {
    if (path.len == 0) {
        return name;
    }
    return std.fmt.allocPrint(arena, "{s}.{s}", .{ path, name });
}

test {
    _ = @import("toml-config.test.zig");
}
