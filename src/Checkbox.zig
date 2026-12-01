/// A clickable label that also includes a checkbox to display the
/// checkbox state.
pub const Checkbox = @This();

checked: bool = false,
font: *Font = undefined,
font_name: ?[]const u8 = null,
text_size: TextSize = .normal,
text: []const u8 = "",
translated: []const u8 = "",
elements: ArrayList(TextElement) = .empty,
line_spacing: f32 = 0,
side: enum { start, end } = .end,
spacing: f32 = 0,
checkbox_size: Size = .{ .width = 0, .height = 0 },
on: ?[]const u8 = null,
on_texture: ?*Texture = null,
off: ?[]const u8 = null,
off_texture: ?*Texture = null,

on_change: Entity.Callback = .empty,
on_ui_event: Entity.Callback = .empty,

/// Return true if this button can be interacted with.
pub inline fn clickable(checkbox: *const Checkbox) bool {
    // A button is interactable if it has an event handler
    // or if it can be toggled.
    if (checkbox.on_change.func != null) return true;
    if (checkbox.on_ui_event.func != null) return true;
    return true;
}

pub inline fn format(
    self: *const Checkbox,
    out: *std.Io.Writer,
) std.Io.Writer.Error!void {
    if (self.text.len > 0) {
        _ = try out.write(" text=");
        _ = try out.write(self.text);
    }
    if (self.checked) {
        _ = try out.write(" checked=");
        if (self.checked) {
            _ = try out.write("true");
        } else {
            _ = try out.write("false");
        }
    }
    if (!std.mem.eql(u8, self.text, self.translated) and self.translated.len > 0) {
        _ = try out.write(" translated=");
        _ = try out.write(self.translated);
    }
    if (self.checkbox_size.height > 0 or self.checkbox_size.width > 0) {
        _ = try out.print(" checkbox_size={d:1.0}x{d:1.0}", .{
            self.checkbox_size.width,
            self.checkbox_size.height,
        });
    }
    if (self.font_name) |font| {
        if (font.len > 0) {
            _ = try out.write(" font=");
            _ = try out.write(font);
        }
    }
    if (self.on_change.func != null) {
        _ = try out.write(" on_change");
    }
}

/// Draw a radio box combined with a text label.
pub inline fn draw(
    self: *const Checkbox,
    entity: *Entity,
    display: *Display,
    _: Vector, //parent_scroll_offset: Vector,
    parent_clip: ?Clip,
    scroll_offset: Vector,
) void {

    // Draw the text
    const loc: Vector = switch (self.side) {
        .start => .{
            .x = entity.rect.x + entity.pad.left + scroll_offset.x + self.checkbox_size.width + self.spacing,
            .y = entity.rect.y + entity.pad.top + scroll_offset.y,
        },
        .end => .{
            .x = entity.rect.x + entity.pad.left + scroll_offset.x,
            .y = entity.rect.y + entity.pad.top + scroll_offset.y,
        },
    };
    const text_colour = entity.style.text(display.theme, entity.colour);
    drawTextElements(
        self.elements.items,
        loc,
        text_colour,
        display,
        parent_clip,
        self.text_size,
    );

    // Draw the checkbox
    const checkbox = self.checkbox_size;
    var dest: Rect = switch (self.side) {
        .start => .{
            .x = entity.rect.x + entity.pad.left,
            .y = entity.rect.y + (entity.rect.height / 2) - (checkbox.height / 2),
            .width = checkbox.width,
            .height = checkbox.height,
        },
        .end => .{
            .x = entity.rect.x + entity.rect.width - checkbox.width - entity.pad.left,
            .y = entity.rect.y + (entity.rect.height / 2) - (checkbox.height / 2),
            .width = checkbox.width,
            .height = checkbox.height,
        },
    };
    dest = dest.move(scroll_offset);
    if (self.checked) {
        if (self.on_texture) |texture| {
            display.renderTexture(texture.texture, null, &dest);
        }
    } else {
        if (self.off_texture) |texture| {
            display.renderTexture(texture.texture, null, &dest);
        }
    }
}

pub inline fn minimumNeededWidth(
    _: *const Checkbox,
    entity: *const Entity,
    max_width: f32,
) f32 {
    const margins = entity.pad.left + entity.pad.right + entity.type.checkbox.checkbox_size.width;

    const allowed_width = engine.directional_clamp(
        entity.layout.x,
        @max(0, entity.minimum.width - margins),
        @max(0, max_width - margins),
        @max(0, @min(
            entity.maximum.width - margins,
            max_width - margins,
        )),
    );

    switch (entity.layout.x) {
        .shrinks, .grows => return @max(
            Label.layout(entity, allowed_width).width +
                margins +
                entity.type.checkbox.checkbox_size.width,
            entity.minimum.width,
        ),
        //return entity.rect.width + entity.pad.left + entity.type.checkbox.checkbox_size.width
        .fixed => return entity.rect.width,
    }
}

pub inline fn minimumNeededHeight(
    _: *Checkbox,
    entity: *Entity,
    parent_inner_width: f32,
) f32 {
    // Simulate a draw of this entity to see how many lines it
    // would take. This is done when the label is created but also
    // needs to be done here as the width of the label may have changed.
    switch (entity.layout.y) {
        .shrinks, .grows => {
            _ = Label.layout(entity, parent_inner_width);
            return entity.rect.height;
        },
        .fixed => {
            return entity.rect.height;
        },
    }
}

const std = @import("std");
const ArrayList = std.ArrayList;

const engine = @import("engine.zig");
const sdl = engine.sdl;
const err = engine.err;
const warn = engine.warn;
const info = engine.info;
const debug = engine.debug;
const trace = engine.trace;
const Clip = engine.Clip;
const Display = engine.Display;
const Entity = engine.Entity;
const Error = engine.Error;
const Font = engine.Font;
const Texture = engine.Texture;
const TextSize = engine.TextSize;

const Label = @import("Label.zig");

const Rect = Entity.Rect;
const Size = Entity.Size;
const TextElement = Entity.TextElement;
const ToggleState = Entity.ToggleState;
const Vector = Entity.Vector;

const drawTextElements = @import("Label.zig").drawTextElements;
