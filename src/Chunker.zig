//! Chunker splits a string into word slices for rendering in a label.
pub const Chunker = @This();

/// The raw text data we are chunking.
data: []const u8 = "",
form: Form = .text,
style: engine.Theme.Style = .undefined,
attribute: TextElement.Attributes = .none,

pub const Form = enum { text, bbcode };

/// Create a `Chunker` with the data to be split.
pub fn init(
    data: []const u8,
    form: Form,
) Chunker {
    return .{
        .data = data,
        .form = form,
        .style = .undefined,
        .attribute = .none,
    };
}

/// Return the next word or CR token TextElement found in the text data.
pub fn next(
    self: *Chunker,
    font: *Font.Language,
) ?TextElement {
    if (self.data.len == 0) {
        return null;
    }

    // Skip over whitespace
    while (self.data.len > 0) {
        if (is_eol(self.data[0])) {
            if (self.data.len > 1) {
                const a = self.data[0];
                const b = self.data[1];
                if ((a == '\n' and b == '\r') or (a == '\r' and b == '\n')) {
                    self.data.ptr += 1;
                    self.data.len -= 1;
                }
            }
            self.data.ptr += 1;
            self.data.len -= 1;
            return .{
                .text = cr,
                .width = 0,
                .font = font.default,
                .data = null,
                .style = .undefined,
                .attribute = .none,
            };
        }
        if (!is_whitespace(self.data[0])) {
            break;
        }
        self.data.ptr += 1;
        self.data.len -= 1;
    }

    if (self.data.len == 0) return null;

    var in_tag: bool = false;
    if (self.form == .bbcode and self.data[0] == '[') {
        in_tag = true;
    }

    var end: usize = 0;
    while (self.data.len > end) {
        const c = self.data[end];
        if (c == ']' and in_tag) {
            err("check tag {q} {any}", .{ self.data[1..end], self.attribute });
            if (std.ascii.eqlIgnoreCase(self.data[1..end], "tinted")) {
                self.style = .tinted;
                self.data = self.data[end + 1 ..];
                in_tag = false;
                return self.next(font);
            } else if (std.ascii.eqlIgnoreCase(self.data[1..end], "/tinted")) {
                self.style = .undefined;
                self.data = self.data[end + 1 ..];
                in_tag = false;
                return self.next(font);
            } else if (std.ascii.eqlIgnoreCase(self.data[1..end], "sup")) {
                self.attribute.superscript = true;
                self.data = self.data[end + 1 ..];
                in_tag = false;
                return self.next(font);
            } else if (std.ascii.eqlIgnoreCase(self.data[1..end], "/sup")) {
                self.attribute.superscript = false;
                self.data = self.data[end + 1 ..];
                in_tag = false;
                return self.next(font);
            } else if (std.ascii.eqlIgnoreCase(self.data[1..end], "u")) {
                self.attribute.underline = true;
                self.data = self.data[end + 1 ..];
                in_tag = false;
                return self.next(font);
            } else if (std.ascii.eqlIgnoreCase(self.data[1..end], "/u")) {
                self.attribute.underline = false;
                self.data = self.data[end + 1 ..];
                in_tag = false;
                return self.next(font);
            } else if (std.ascii.eqlIgnoreCase(self.data[1..end], "i")) {
                self.attribute.italic = true;
                self.data = self.data[end + 1 ..];
                in_tag = false;
                return self.next(font);
            } else if (std.ascii.eqlIgnoreCase(self.data[1..end], "/i")) {
                self.attribute.italic = false;
                self.data = self.data[end + 1 ..];
                in_tag = false;
                return self.next(font);
            } else if (std.ascii.eqlIgnoreCase(self.data[1..end], "b")) {
                self.attribute.bold = true;
                self.data = self.data[end + 1 ..];
                in_tag = false;
                return self.next(font);
            } else if (std.ascii.eqlIgnoreCase(self.data[1..end], "/b")) {
                self.attribute.bold = false;
                self.data = self.data[end + 1 ..];
                in_tag = false;
                return self.next(font);
            } else {
                warn("unknown tag = {s} in_tag={any}", .{ self.data[0 .. end + 1], in_tag });
                in_tag = false;
                const value = self.data[0 .. end + 1];
                self.data = self.data[end + 1 ..];
                return .{
                    .text = value,
                    .width = 0,
                    .font = font.default,
                    .data = null,
                    .style = self.style,
                    .attribute = self.attribute,
                };
            }
        }
        if (c == '\\' and self.data.len > end + 1 and self.data[end + 1] == 'n') {
            if (end == 0) {
                self.data.ptr += 2;
                self.data.len -= 2;
                return .{
                    .text = cr,
                    .width = 0,
                    .font = font.default,
                    .data = null,
                    .style = self.style,
                    .attribute = self.attribute,
                };
            }
            break;
        }
        if (is_whitespace_or_eol(c) or (end > 0 and c == '[' and self.form == .bbcode)) break;
        end += 1;
    }

    const value = self.data[0..end];
    self.data = self.data[end..];

    return .{
        .text = value,
        .font = guess_language(value, font),
        .width = 0,
        .data = null,
        .style = self.style,
        .attribute = self.attribute,
    };
}

const cr = "\n";

/// Returns true if an ascii character a whitespace character, not including eof/eol.
pub inline fn is_whitespace(c: u8) bool {
    return c == ' ' or c == '\t';
}

/// Returns true if an ascii character is a whitespace, line ending, or file ending character.
pub inline fn is_whitespace_or_eol(c: u8) bool {
    return c == ' ' or c == '\n' or c == '\r' or c == '\t' or c == 0;
}

/// Returns true if a character is a line ending or file ending character.
pub inline fn is_eol(c: u8) bool {
    return c == '\n' or c == '\r' or c == 0;
}

/// Attempt to guess the language of a string based on unicode character ranges.
pub fn guess_language(word: []const u8, font: *Font.Language) *Font {
    var lang = Lang.unknown;
    var v = Utf8View.init(word) catch {
        return font.default;
    };
    var it = v.iterator();
    while (it.nextCodepoint()) |c| {
        // Grouping characters are not meaningful for detecting language
        if (c == '{' or c == '}' or c == '[' or c == ']' or c == '(' or c == ')') continue;

        var x = Lang.unknown;
        if (is_greek_letter(c)) {
            x = .greek;
        } else if (is_english_letter(c)) {
            x = .english;
        } else if (is_korean_letter(c)) {
            x = .korean;
        } else if (is_chinese_letter(c)) {
            x = .chinese;
        } else if (c == ' ' or c == '\n' or c == '\t' or c == '"' or c == '\'' or c == '“' or c == '”' or c == '‘' or c == '’' or c == '?') {
            continue;
        } else if (is_greek_punctuation(c)) {
            continue;
        } else if (is_chinese_punctuation(c)) {
            if (lang == .unknown or lang == .chinese)
                lang = .chinese
            else
                return font.default;
            continue;
        } else if (is_english_punctuation(c)) {
            if (lang == .greek) return font.default;
            continue;
        } else {
            return font.default;
        }
        if (lang == .unknown) {
            lang = x;
            continue;
        }
        if (lang != x) {
            warn("Mixed language. Detection failed. {s}", .{word});
            return font.default;
        }
    }
    //debug("    chunk {t} {s}", .{ lang, word });
    return switch (lang) {
        .english => font.english,
        .greek => font.greek,
        .chinese => font.chinese,
        .korean => font.korean,
        else => font.default,
    };
}

pub inline fn is_english_punctuation(c: u21) bool {
    return (c == '.' or c == '?' or c == ',' or c == '"' or c == '\'' or c == '!' or c == '/' or c == '\u{2018}' or c == '\u{2019}' or c == '(' or c == ')' or c == ';' or c == '-' or c == ':');
}

pub inline fn is_greek_punctuation(c: u21) bool {
    return (c == '.' or c == ';' or c == ',' or c == '"' or c == '!' or c == '·' or c == '«' or c == '»' or c == ':');
}

pub inline fn is_chinese_punctuation(c: u21) bool {
    return (c == '【' or c == '】' or c == '「' or c == '」' or c == '。' or c == '！' or c == '、' or c == '，' or c == '（' or c == '）');
}

pub inline fn is_english_letter(c: u21) bool {
    return (c >= 'A' and c <= 'Z') or (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9');
}

pub inline fn is_greek_letter(c: u21) bool {
    return (c >= '\u{0370}' and c <= '\u{03FF}') or (c >= '\u{1f00}' and c <= '\u{1ffF}');
}

pub inline fn is_korean_letter(c: u21) bool {
    return (c >= '\u{1100}' and c <= '\u{11ff}') or
        (c >= '\u{ac00}' and c <= '\u{d7af}') or
        (c >= '\u{3130}' and c <= '\u{318f}') or
        (c >= '\u{a960}' and c <= '\u{a97f}') or
        (c >= '\u{d7b0}' and c <= '\u{d7ff}');
}

pub inline fn is_chinese_letter(c: u21) bool {
    //https://stackoverflow.com/questions/1366068/whats-the-complete-range-for-chinese-characters-in-unicode
    return (c >= '\u{4e00}' and c <= '\u{9fff}') or
        (c >= '\u{3400}' and c <= '\u{4dbf}') or
        (c >= '\u{20000}' and c <= '\u{2a6df}') or
        (c >= '\u{2b740}' and c <= '\u{2ebef}') or
        (c >= '\u{30000}' and c <= '\u{323af}') or
        (c >= '\u{f900}' and c <= '\u{faff}') or
        (c >= '\u{2e80}' and c <= '\u{2fdf}');
}

test "detect_chinese" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var display = try headless_display(allocator, io, 1024, 720, 2);
    defer display.destroy();

    try expect(display.font.chinese != display.font.english);
    try expect(display.font.chinese != display.font.default);

    var data = Chunker.init("中文", .text);
    var item = data.next(&display.font);
    try expectEqualStrings("中文", item.?.text);
    try expectEqual(display.font.chinese, item.?.font);
    item = data.next(&display.font);
    try expectEqual(null, item);

    data = Chunker.init("中文（繁體）", .bbcode);
    try expectEqualStrings("中文（繁體）", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));
}

test "ending_check" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var display = try headless_display(allocator, io, 1024, 720, 2);
    defer display.destroy();

    var data = Chunker.init("Mark 5", .text);
    try expectEqualStrings("Mark", data.next(&display.font).?.text);
    try expectEqualStrings("5", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("Mark 5\n", .text);
    try expectEqualStrings("Mark", data.next(&display.font).?.text);
    try expectEqualStrings("5", data.next(&display.font).?.text);
    try expectEqualStrings("\n", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("Mark 5\n", .text);
    try expectEqual(false, data.next(&display.font).?.isCR());
    try expectEqual(false, data.next(&display.font).?.isCR());
    try expectEqual(true, data.next(&display.font).?.isCR());
    try expectEqual(null, data.next(&display.font));
}

test "bbcode" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var display = try headless_display(allocator, io, 1024, 720, 2);
    defer display.destroy();

    var data = Chunker.init("hello [tinted]fix[/tinted] [sup]goodbye[/sup]", .bbcode);
    try expectEqualStrings("hello", data.next(&display.font).?.text);
    try expectEqualStrings("fix", data.next(&display.font).?.text);
    try expectEqualStrings("goodbye", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("hello [tinted]fix[/tinted] [sup]goodbye hi[/sup] cat", .bbcode);
    try expectEqual(.undefined, data.next(&display.font).?.style); // hello
    try expectEqual(.tinted, data.next(&display.font).?.style); // fix
    try expectEqual(true, data.next(&display.font).?.attribute.superscript); // goodbye
    try expectEqual(true, data.next(&display.font).?.attribute.superscript); // hi
    try expectEqual(false, data.next(&display.font).?.attribute.superscript); // cat
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("live [sup][tinted]fix[/tinted][/sup] cat", .bbcode);
    try expectEqual(false, data.next(&display.font).?.attribute.superscript); // live
    try expectEqual(true, data.next(&display.font).?.attribute.superscript); // fix
    try expectEqual(false, data.next(&display.font).?.attribute.superscript); // cat
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("a [sup][tinted]1[/tinted][/sup] cat", .bbcode);
    try expectEqual(.undefined, data.next(&display.font).?.style);
    try expectEqual(.tinted, data.next(&display.font).?.style);
    try expectEqual(.undefined, data.next(&display.font).?.style);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("a [unknown]1[/unknown] cat", .bbcode);
    try expectEqualStrings("a", data.next(&display.font).?.text);
    try expectEqualStrings("[unknown]", data.next(&display.font).?.text);
    try expectEqualStrings("1", data.next(&display.font).?.text);
    try expectEqualStrings("[/unknown]", data.next(&display.font).?.text);
    try expectEqualStrings("cat", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));
}

test "punctuation_filter" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var display = try headless_display(allocator, io, 1024, 720, 2);
    defer display.destroy();

    // The first word is completely English. The second word is Greek.
    // It's not ideal that the punctuation is swept up and becomes Greek,
    // but it is functional for now.

    const text = "Letters “τε”?";
    var chunker = Chunker.init(text, .text);
    try expectEqualStrings("Letters", chunker.next(&display.font).?.text);
    try expectEqualStrings("“τε”?", chunker.next(&display.font).?.text);
    try expectEqual(null, chunker.next(&display.font));

    chunker = Chunker.init(text, .text);
    try expectEqual(display.font.english, chunker.next(&display.font).?.font);
    try expectEqual(display.font.greek, chunker.next(&display.font).?.font);
}

test "read_chunks" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var display = try Display.create(allocator, io, try getTestConfig(io));
    defer display.destroy();
    try display.setDefaultFont("Roboto-Light", .unknown, .{});
    try expectEqual(1, display.fonts.items.len);
    try display.setDefaultFont("Roboto-Black", .greek, .{});
    try display.setDefaultFont("Roboto-Black", .english, .{});
    try display.setDefaultFont("Roboto-Bold", .chinese, .{});
    try display.setDefaultFont("Roboto-Thin", .korean, .{});
    try expectEqual(4, display.fonts.items.len);

    var data = Chunker.init("the fish", .bbcode);
    try expectEqualStrings("the", data.next(&display.font).?.text);
    try expectEqualStrings("fish", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("", .text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("τίς βλέπει", .bbcode);
    try expectEqualStrings("τίς", data.next(&display.font).?.text);
    try expectEqualStrings("βλέπει", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("God, god.", .text);
    try expectEqualStrings("God,", data.next(&display.font).?.text);
    try expectEqualStrings("god.", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("fish\ncat\n", .bbcode);
    try expectEqualStrings("fish", data.next(&display.font).?.text);
    try expectEqualStrings("\n", data.next(&display.font).?.text);
    try expectEqualStrings("cat", data.next(&display.font).?.text);
    try expectEqualStrings("\n", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("  'fish'   \n     [cat]      \n", .text);
    try expectEqualStrings("'fish'", data.next(&display.font).?.text);
    try expectEqualStrings("\n", data.next(&display.font).?.text);
    try expectEqualStrings("[cat]", data.next(&display.font).?.text);
    try expectEqualStrings("\n", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("fish\n\ncat", .bbcode);
    try expectEqualStrings("fish", data.next(&display.font).?.text);
    try expectEqualStrings("\n", data.next(&display.font).?.text);
    try expectEqualStrings("\n", data.next(&display.font).?.text);
    try expectEqualStrings("cat", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("fish\r\n\n\rcat", .bbcode);
    try expectEqualStrings("fish", data.next(&display.font).?.text);
    try expectEqualStrings("\n", data.next(&display.font).?.text);
    try expectEqualStrings("\n", data.next(&display.font).?.text);
    try expectEqualStrings("cat", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("\\ncat", .text);
    try expectEqualStrings("\n", data.next(&display.font).?.text);
    try expectEqualStrings("cat", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("fish\\cat", .text);
    try expectEqualStrings("fish\\cat", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("fish\\ncat", .bbcode);
    try expectEqualStrings("fish", data.next(&display.font).?.text);
    try expectEqualStrings("\n", data.next(&display.font).?.text);
    try expectEqualStrings("cat", data.next(&display.font).?.text);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("fish 你好 한국어 ἄρτος", .bbcode);
    try expectEqual(display.font.english, data.next(&display.font).?.font);
    try expectEqual(display.font.chinese, data.next(&display.font).?.font);
    try expectEqual(display.font.korean, data.next(&display.font).?.font);
    try expectEqual(display.font.greek, data.next(&display.font).?.font);
    try expectEqual(null, data.next(&display.font));

    data = Chunker.init("fish, 你好, 한국어, ἄρτος,", .text);
    try expectEqual(display.font.english, data.next(&display.font).?.font);
    try expectEqual(display.font.chinese, data.next(&display.font).?.font);
    try expectEqual(display.font.korean, data.next(&display.font).?.font);
    try expectEqual(display.font.greek, data.next(&display.font).?.font);
    try expectEqual(null, data.next(&display.font));
}

test "guess_fail" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var display = try Display.create(allocator, io, try getTestConfig(io));
    defer display.destroy();
    try display.setDefaultFont("Roboto-Black", .unknown, .{});
    try expectEqual(1, display.fonts.items.len);
    try display.setDefaultFont("Roboto-Bold", .chinese, .{});
    try display.setDefaultFont("Roboto-Bold", .greek, .{});
    try display.setDefaultFont("Roboto-Bold", .english, .{});
    try display.setDefaultFont("Roboto-Thin", .korean, .{});
    try expectEqual(3, display.fonts.items.len);

    //var display = try headless_display(allocator, io, 1024, 720, 2);
    //defer display.destroy();

    const panel = try display.addPanel(.{
        .minimum = .{ .width = 5, .height = 8 },
        .type = .{ .panel = .{ .spacing = 0, .direction = .horizontal } },
        .layout = .{ .x = .shrinks, .y = .shrinks },
    });
    try expectEqual(5, panel.minimumNeededWidth(500));
    try expectEqual(8, panel.minimumNeededHeight(500));

    {
        var data = Chunker.init("fish", .text);
        try expectEqual(display.font.english, data.next(&display.font).?.font);
    }

    {
        var data = Chunker.init("2", .text);
        try expectEqual(display.font.english, data.next(&display.font).?.font);
    }
}

const std = @import("std");
const unicode = std.unicode;
const Utf8View = std.unicode.Utf8View;
const eql = std.mem.eql;
const expect = std.testing.expect;
const expectEqualDeep = std.testing.expectEqualDeep;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;

const praxis = @import("praxis");
const Lang = praxis.Lang;

const TextElement = @import("Entity.zig").TextElement;

const engine = @import("engine.zig");
const Display = engine.Display;
const Font = engine.Font;
const getTestConfig = engine.getTestConfig;
const headless_display = engine.headless_display;

const TextSize = engine.TextSize;
const debug = engine.log.debug;
const warn = engine.log.warn;
const err = engine.log.err;
