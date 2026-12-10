//
// Matches test names against the wildcard patterns people type on the smk command line, so
// `smk 'create-*'` selects every test whose name starts with `create-`.
//

const std = @import("std");

const assert = std.debug.assert;

//
// Reports whether `text` matches `pattern`, where `*` matches any run of characters (including
// none) and `?` matches exactly one character. Every other character matches itself.
//
// Used by selection.zig to decide which tests a pattern selects. It walks both strings once,
// returning to the last `*` on a mismatch, so a pattern of many stars cannot take exponential time.
//
pub fn is_glob_match(pattern: []const u8, text: []const u8) bool {
    var pattern_index: usize = 0;
    var text_index: usize = 0;
    var star_pattern_index: ?usize = null;
    var star_text_index: usize = 0;

    //
    // Each pass either moves text_index forward or moves pattern_index forward over a star, so the
    // loop ends within one pass per character of both strings for every star in the pattern.
    //
    const iterations_max = (pattern.len + 1) * (text.len + 1) + pattern.len + 1;
    var iterations: usize = 0;
    while (text_index < text.len) {
        iterations += 1;
        assert(iterations <= iterations_max);

        if (pattern_index < pattern.len) {
            const pattern_char = pattern[pattern_index];
            if (pattern_char == '*') {
                star_pattern_index = pattern_index;
                star_text_index = text_index;
                pattern_index += 1;
                continue;
            }
            if (pattern_char == '?' or pattern_char == text[text_index]) {
                pattern_index += 1;
                text_index += 1;
                continue;
            }
        }

        if (star_pattern_index) |star_index| {
            star_text_index += 1;
            text_index = star_text_index;
            pattern_index = star_index + 1;
            continue;
        }
        return false;
    }

    while (pattern_index < pattern.len) {
        if (pattern[pattern_index] != '*') {
            return false;
        }
        pattern_index += 1;
    }
    assert(pattern_index == pattern.len);
    assert(text_index == text.len);
    return true;
}

test {
    _ = @import("glob.test.zig");
}
