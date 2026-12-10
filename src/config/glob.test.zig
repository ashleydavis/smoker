//
// Tests glob.zig: checks matching against literal names, `*` and `?` patterns, and the cases that
// must not match.
//

const std = @import("std");
const glob = @import("glob.zig");

const expect = std.testing.expect;

//
// A literal pattern matches only the identical name.
//
test "a literal pattern matches only its own name" {
    try expect(glob.is_glob_match("version", "version"));
    try expect(!glob.is_glob_match("version", "versions"));
    try expect(!glob.is_glob_match("versions", "version"));
    try expect(!glob.is_glob_match("version", ""));
}

//
// A star matches any run of characters, including an empty one, at the start, middle or end.
//
test "a star matches any run of characters" {
    try expect(glob.is_glob_match("create-*", "create-component"));
    try expect(glob.is_glob_match("create-*", "create-"));
    try expect(glob.is_glob_match("*-tenant", "api-tenant"));
    try expect(glob.is_glob_match("a*c", "abbbc"));
    try expect(glob.is_glob_match("*", ""));
    try expect(glob.is_glob_match("**", "anything"));
    try expect(!glob.is_glob_match("create-*", "deploy"));
    try expect(!glob.is_glob_match("*-tenant", "tenant-api"));
}

//
// A star must backtrack when an early guess fails: `*b` against `abab` has to skip the first `b`.
//
test "a star backtracks after a mismatch" {
    try expect(glob.is_glob_match("*b", "abab"));
    try expect(glob.is_glob_match("a*b*c", "axbyybzc"));
    try expect(!glob.is_glob_match("a*b*c", "axbyyz"));
}

//
// A question mark matches exactly one character.
//
test "a question mark matches exactly one character" {
    try expect(glob.is_glob_match("v?rsion", "version"));
    try expect(!glob.is_glob_match("v?rsion", "vrsion"));
    try expect(!glob.is_glob_match("?", ""));
}

//
// An empty pattern matches only an empty name.
//
test "an empty pattern matches only an empty name" {
    try expect(glob.is_glob_match("", ""));
    try expect(!glob.is_glob_match("", "a"));
}
