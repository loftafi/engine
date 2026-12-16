/// Display describes how to draw all visual entities onto the main
/// application window. Typically one app has one display window.
/// Typically a display consists of one or more panels. A background
/// panel, a main panel, and sometimes a user interface overlay.
pub const Display = @This();

allocator: Allocator,
io: std.Io,

window: *sdl.SDL_Window,
renderer: *sdl.SDL_Renderer,
mix: *mixer.MIX_Mixer,

/// Main game loop runs until quit is requested.
state: enum { running, paused, ending } = .running,

/// When an entity is added, moved, resized or removed, then
/// all entities on the screen will need to be refreshed.
/// Setting this to `true` causes the `relayout()` function
/// to be called before the next `draw()` is requested.
need_relayout: bool,

/// Normally it is only possible to navigate to, focus, hover,
/// or tap on `can_focus` items. In `accessibility` mode,
/// extra entities such as titles or guidance text entities
/// can also be navigated onto. These special entities must
/// be given the given `accessibility_focus` option.
blind_accessibility: bool,

/// Used to calculate frame rate in microseconds.
last_draw: i64,

/// Duration between each frame in microseconds.
last_delta: i64,

/// A list of read only resources is loaded from a resource
/// bundle, or an on disk development directory. This may
/// include images, fonts, audio, or text data files.
resources: Resources,

/// A list of all active fonts loaded from the resources bundle.
fonts: ArrayList(*Font),

font: Font.Language,

/// Translates the default provided text into a specific language
/// using a csv translation file
translation: Translation,
current_language: Lang,

/// Cache of currently loaded textures.
textures: std.AutoHashMapUnmanaged(u64, *Texture),
textures_lock: std.Io.RwLock,

/// A list of all active fonts loaded from the resources bundle.
required_resource: std.AutoHashMapUnmanaged(u64, *const Resource),

/// Cache of currently loaded audio files.
audio_cache: ?*Audio,
audio_cache_lock: std.Io.RwLock,

/// Four possible theme options are available.
themes: []*Theme,

/// Current theme choice.
theme: *Theme,

/// The tab key, arrow keys, or game controler may be used
/// to switch between focussable user interface entities.
focussed: ?*Entity,

/// When the mouse is clicked dcown on a scrollable/movable
/// entities, this is the current entity that is being
/// scrolled/moved.
scrolling: ?*Entity,

/// When a user clicks to begin a scroll action, the scroll
/// movement begins from a specific point on the screen.
/// This is used to calculate how far an item has been
/// pushed/dragged
scroll_start: Vector = .{ .x = 0, .y = 0 },
scroll_initial_offset: Vector = .{ .x = 0, .y = 0 },

/// Some devices have screen notches and cutouts.
safe_area: Clip = .{ .left = 0, .right = 0, .top = 0, .bottom = 0 },

/// Most recently read safe area reported by the operating system. Used to
/// detect if the safe area has changed.
physical_safe_area: sdl.SDL_Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 },

/// One user interface entity may be marked as selected to recieve
/// keyboard input
selected: ?*Entity,

/// If the user at some point navigates using a keyboard or
/// controller, `keyboard_activity` is set to `true`
keyboard_activity: bool,

draw_cursor: ?*const fn (
    renderer: *sdl.SDL_Renderer,
    entity_type: Entity.Type,
    theme: *Theme,
    rect: Rect,
) void = null,

/// One user interface entity may be rendered differently
/// when the mouse/pointer is floating over that entity.
/// i.e. A button might light up when the mouse hovers above it.
hovered: ?*Entity,

// TextSize contains the height in pixels _before_ display
// scaling. It is defined at comptime. For example, if
// `TextHeight.pixels` defined as 16 pixels, this becomes the
// default height across all device types. If a device has a
// double or triple pixel density, then Font entities are multiplied
// by two or three, to become 32 (double) or 48 (triple) pixels.

/// A normal density screen has a display scale of 1, and a retina
/// screen has a display scale of 2. For text to appear normal
/// It must be enlarged by the display scale. i.e. On a retina
/// screen, a text height of 16 must be multiplied by 2 on a
/// retnia screen so it is 32 pixels high.
display_scale: f32,

/// Used when user adjusts the global size of the interface
user_scale: f32,

/// The actual scale is the display_scale * user_scale
scale: f32,

/// iOS and retina mac displays report the mouse position according
/// to traditional dimensions (i.e. 1920x1080) rather than actual
/// pixels (i.e. 3840x2160). A mouse/tap at 100x100, must be
/// translated to the physical pixel/entity position of 200x200.
controller_scale: f32,

root: Entity = .{
    .name = "root",
    .aria_label = null,
    .focus = .never_focus,
    .rect = .{ .x = 0, .y = 0, .width = 100, .height = 100 },
    .maximum = .{ .width = 100, .height = 100 },
    .layout = .{ .x = .grows, .y = .grows },
    .child_align = .{ .x = .centre, .y = .start },
    .colour = .{},
    .background = .{ .colour = .{ .a = 0 } },
    .pad = .{ .left = 0, .right = 0, .top = 0, .bottom = 0 },
    .border_colour = .{},
    .border_width = 0,
    .type = .{ .panel = .{ .direction = .centre, .spacing = 0 } },
    .on_resized = .empty,
    .on_visibility = .empty,
},
animators: ArrayList(Animator),

keybindings: std.AutoHashMapUnmanaged(Key, Entity.Callback),
on_resized: Entity.BoolCallback,
event_hook: U32Callback,
theme_change: Callback,
startup_hook: Callback,
shutdown_hook: Callback,
on_panel_change: Entity.PanelChangeCallback,

bucket: StringBucket,
config: Config,

const empty: Display = .{};

pub fn create(
    gpa: Allocator,
    io: std.Io,
    config: Config,
) (Error || std.Io.Dir.StatError || std.Io.File.OpenError)!*Display {
    info("Initialising Display. {s} {s}", .{
        config.app_name orelse "Unknown",
        config.app_version orelse "0.0.0",
    });

    var bucket = StringBucket.init(gpa);
    errdefer bucket.deinit();

    _ = sdl.SDL_SetAppMetadata(
        if (config.app_name != null) try bucket.addZ(config.app_name.?) else "Engine",
        if (config.app_version != null) try bucket.addZ(config.app_version.?) else "0.0.0",
        if (config.app_id != null) try bucket.addZ(config.app_id.?) else "example",
    );

    if (log.minimum_log_level == .trace or log.minimum_log_level == .debug) {
        _ = sdl.SDL_SetLogPriority(sdl.SDL_LOG_CATEGORY_GPU, sdl.SDL_LOG_PRIORITY_DEBUG);
        _ = sdl.SDL_SetLogPriority(sdl.SDL_LOG_CATEGORY_VIDEO, sdl.SDL_LOG_PRIORITY_DEBUG);
        _ = sdl.SDL_SetLogPriority(sdl.SDL_LOG_CATEGORY_ERROR, sdl.SDL_LOG_PRIORITY_DEBUG);
        _ = sdl.SDL_SetLogPriority(sdl.SDL_LOG_CATEGORY_RENDER, sdl.SDL_LOG_PRIORITY_DEBUG);
        _ = sdl.SDL_SetLogPriority(sdl.SDL_LOG_CATEGORY_SYSTEM, sdl.SDL_LOG_PRIORITY_DEBUG);
        _ = sdl.SDL_SetLogPriority(sdl.SDL_LOG_CATEGORY_APPLICATION, sdl.SDL_LOG_PRIORITY_DEBUG);
    } else {
        _ = sdl.SDL_SetLogPriority(sdl.SDL_LOG_CATEGORY_GPU, sdl.SDL_LOG_PRIORITY_INFO);
        _ = sdl.SDL_SetLogPriority(sdl.SDL_LOG_CATEGORY_VIDEO, sdl.SDL_LOG_PRIORITY_INFO);
        _ = sdl.SDL_SetLogPriority(sdl.SDL_LOG_CATEGORY_ERROR, sdl.SDL_LOG_PRIORITY_INFO);
        _ = sdl.SDL_SetLogPriority(sdl.SDL_LOG_CATEGORY_RENDER, sdl.SDL_LOG_PRIORITY_INFO);
        _ = sdl.SDL_SetLogPriority(sdl.SDL_LOG_CATEGORY_SYSTEM, sdl.SDL_LOG_PRIORITY_INFO);
        _ = sdl.SDL_SetLogPriority(sdl.SDL_LOG_CATEGORY_APPLICATION, sdl.SDL_LOG_PRIORITY_DEBUG);
    }

    log.default_sdl_log = sdl.SDL_GetDefaultLogOutputFunction();
    sdl.SDL_SetLogOutputFunction(log.sdl_log_callback, null);

    _ = switch (config.orientation) {
        .any => sdl.SDL_SetHint(sdl.SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight Portrait PortraitUpsideDown"),
        .vertical => sdl.SDL_SetHint(sdl.SDL_HINT_ORIENTATIONS, "Portrait PortraitUpsideDown"),
        .horizontal => sdl.SDL_SetHint(sdl.SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight"),
    };

    //if (!sdl.SDL_Init(sdl.SDL_INIT_VIDEO | sdl.SDL_INIT_EVENTS | sdl.SDL_INIT_AUDIO | sdl.SDL_INIT_GAMEPAD | sdl.SDL_INIT_JOYSTICK)) {
    if (!sdl.SDL_Init(sdl.SDL_INIT_VIDEO | sdl.SDL_INIT_EVENTS | sdl.SDL_INIT_AUDIO)) {
        err("sdl setup failed. {s}", .{sdl.SDL_GetError()});
        return error.GraphicsInitFailed;
    }

    if (!mixer.MIX_Init()) {
        err("mixer setup failed. {s}", .{sdl.SDL_GetError()});
        return error.AudioInitFailed;
    }

    const mix = mixer.MIX_CreateMixerDevice(mixer.SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, &audio_config);
    if (mix == null) {
        err("create mixer device failed. {s}", .{sdl.SDL_GetError()});
        return error.AudioInitFailed;
    }
    //mixer.MIX_SetMasterGain(display.mix, DEFAULT_SOUND_VOLUME);

    var gui_flags: u64 = 0;
    if (config.full_screen)
        gui_flags = sdl.SDL_WINDOW_FULLSCREEN |
            sdl.SDL_WINDOW_BORDERLESS |
            sdl.SDL_WINDOW_RESIZABLE;

    const window = sdl.SDL_CreateWindow(
        try bucket.addZ(config.app_name orelse "Engine"),
        if (config.width == 0) 600 else @intCast(config.width),
        if (config.height == 0) 800 else @intCast(config.height),
        sdl.SDL_WINDOW_RESIZABLE | sdl.SDL_WINDOW_HIGH_PIXEL_DENSITY | gui_flags,
    ) orelse {
        err("SDL_CreateWindow failed: {s}", .{sdl.SDL_GetError()});
        return error.WindowCreationFailed;
    };
    _ = sdl.SDL_SetWindowMinimumSize(
        window,
        if (config.min_width == 0) 200 else @intCast(config.min_width),
        if (config.min_height == 0) 200 else @intCast(config.min_height),
    );

    const renderer = sdl.SDL_CreateRenderer(window, pick_driver()) orelse {
        err("No Renderer initialised. {s}", .{sdl.SDL_GetError()});
        return error.GraphicsRendererFailed;
    };

    _ = sdl.SDL_SetRenderVSync(renderer, 1);

    const current_driver = sdl.SDL_GetRendererName(renderer).?;

    const count = sdl.SDL_GetNumRenderDrivers();
    var renderer_info: ArrayList(u8) = .empty;
    defer renderer_info.deinit(gpa);
    var i: c_int = 0;
    while (i < count) : (i += 1) {
        const driver = sdl.SDL_GetRenderDriver(i).?;
        try renderer_info.print(gpa, " {s}", .{std.mem.span(driver)});
        if (std.mem.orderZ(u8, current_driver, driver) == .eq)
            try renderer_info.appendSlice(gpa, " (selected)");
    }
    info("Renderer:{s}", .{renderer_info.items});

    var pixel_width: c_int = 0;
    var pixel_height: c_int = 0;
    _ = sdl.SDL_GetWindowSizeInPixels(window, &pixel_width, &pixel_height);

    var window_width: c_int = 0;
    var window_height: c_int = 0;
    _ = sdl.SDL_GetWindowSize(window, &window_width, &window_height);

    // What adjustment is needed for text to appear "normal"
    const display_scale = sdl.SDL_GetWindowDisplayScale(window);

    const display_id = sdl.SDL_GetDisplayForWindow(window);
    const controller_scale = sdl.SDL_GetDisplayContentScale(display_id);
    info("window_size={d}x{d} window_pixels={d}x{d} display_scale={d}", .{
        window_width,
        window_height,
        pixel_width,
        pixel_height,
        display_scale,
    });

    const now = std.Io.Timestamp.now(io, .real).toMilliseconds();

    var themes = try gpa.alloc(*Theme, Theme.default_themes.len);
    errdefer gpa.free(themes);
    for (0..themes.len) |x| {
        themes[x] = try gpa.create(Theme);
        errdefer gpa.free(themes[x]);
        themes[x].* = Theme.default_themes[x];
    }
    const default_theme = themes[0];

    seed(io);

    var display = try gpa.create(Display);
    display.* = .{
        .allocator = gpa,
        .io = io,
        .hovered = null,
        .selected = null,
        .keyboard_activity = false,
        .focussed = null,
        .scrolling = null,
        .on_resized = .empty,
        .on_panel_change = .empty,
        .current_language = .unknown,
        .need_relayout = true,
        .state = .running,
        .translation = .empty,
        .blind_accessibility = false,
        .animators = .empty,
        .keybindings = .empty,
        .event_hook = .empty,
        .theme_change = .empty,
        .bucket = bucket,
        .resources = try resources_sdl.init(gpa, io, &config),
        .required_resource = .empty,
        .config = config,
        .mix = mix.?,
        .renderer = renderer,
        .window = window,
        .font = undefined,
        .fonts = .empty,
        .textures = .empty,
        .textures_lock = .init,
        .themes = themes,
        .theme = default_theme,
        .audio_cache = null,
        .audio_cache_lock = .init,
        .last_draw = now,
        .last_delta = now,
        .startup_hook = .empty,
        .shutdown_hook = .empty,

        .controller_scale = controller_scale,
        .display_scale = display_scale,
        .user_scale = 1,
        .scale = display_scale * 1, // display_scale * user_scale

        .safe_area = .{ .top = 0, .bottom = 0, .left = 0, .right = 0 },
        .physical_safe_area = .{ .x = 0, .y = 0, .w = 0, .h = 0 },

        .root = .{
            .name = "root",
            .rect = .{
                .x = 0,
                .y = 0,
                .width = @as(f32, @floatFromInt(pixel_width)),
                .height = @as(f32, @floatFromInt(pixel_height)),
            },
            .texture = null,
            .pad = .{ .left = 0, .right = 0, .top = 0, .bottom = 0 },
            .minimum = .{
                .width = @as(f32, @floatFromInt(pixel_width)),
                .height = @as(f32, @floatFromInt(pixel_height)),
            },
            .maximum = .{
                .width = @as(f32, @floatFromInt(pixel_width)),
                .height = @as(f32, @floatFromInt(pixel_height)),
            },
            .layout = .{ .x = .grows, .y = .grows },
            .child_align = .{ .x = .centre, .y = .start },
            .colour = .{},
            .background = .{ .colour = .transparent },
            .border_colour = .{},
            .border_width = 0,
            .type = .{ .panel = .{
                .direction = .centre,
                .spacing = 0,
                .children = .empty,
            } },
            .on_resized = .empty,
            .on_visibility = .empty,
        },
    };
    errdefer display.bucket.deinit();

    if (builtin.abi.isAndroid()) {
        _ = sdl.SDL_AddTimer(500, androidSafeAreaHack, display);
    }

    debug("Initialising resource loader", .{});
    for (config.bundles) |path| {
        try display.resources.load(gpa, io, std.Io.Dir.cwd(), path, null);
    }

    zstbi.init(display.io, display.allocator);
    errdefer zstbi.deinit();

    if (config.desktop_icon) |desktop_icon| {
        try display.requireResourceRecord(desktop_icon, .image);
        if (try display.resources.lookupRandom(desktop_icon, .image)) |resource| {
            var surface: SurfaceInfo = undefined;
            try display.loadImage(&display.resources, resource, &surface);
            defer surface.deinit(gpa);
            if (!sdl.SDL_SetWindowIcon(window, surface.surface))
                err("Failed to set set desktop icon", .{})
            else
                trace("Successfully set desktop icon", .{});
        } else {
            err("No 'desktop icon' in resource bundle.", .{});
        }
    } else {
        info("No config.desktop_icon set.", .{});
    }

    if (config.translation_filename) |translation_filename| {
        try display.requireResourceRecord(translation_filename, .csv);
        if (try display.resources.lookupRandom(translation_filename, .csv)) |resource| {
            const data = try display.resources.read(gpa, io, resource);
            defer gpa.free(data);
            try display.translation.loadTranslationData(gpa, data);
            debug("Translation file '{s}' loaded with {d} translations ({f}).", .{
                translation_filename,
                display.translation.maps.count(),
                display.translation,
            });
        } else {
            err("Translation file '{s}' not found.", .{translation_filename});
        }
    } else {
        warn("No config.translation_filename set", .{});
    }

    // App can accept these keybindings or replace them
    try display.setKeybinding(.f1, .{ .func = @ptrCast(&toggleDevMode), .ptr = display });
    try display.setKeybinding(.@"1", .{ .func = @ptrCast(&toggleDevMode), .ptr = display });
    try display.setKeybinding(.x, .{ .func = @ptrCast(&increaseSize), .ptr = display });
    try display.setKeybinding(.plus, .{ .func = @ptrCast(&increaseSize), .ptr = display });
    try display.setKeybinding(.equals, .{ .func = @ptrCast(&increaseSize), .ptr = display });
    try display.setKeybinding(.minus, .{ .func = @ptrCast(&decreaseSize), .ptr = display });
    try display.setKeybinding(.kp_plus, .{ .func = @ptrCast(&increaseSize), .ptr = display });
    try display.setKeybinding(.kp_minus, .{ .func = @ptrCast(&decreaseSize), .ptr = display });
    try display.setKeybinding(.@"2", .{ .func = @ptrCast(&dumpEntities), .ptr = display });
    try display.setKeybinding(.f2, .{ .func = @ptrCast(&dumpEntities), .ptr = display });
    try display.setKeybinding(.f3, .{ .func = @ptrCast(&rotateTheme), .ptr = display });
    try display.setKeybinding(.f9, .{ .func = @ptrCast(&dumpFonts), .ptr = display });
    if (builtin.mode == .debug) {
        try display.setKeybinding(.f10, .{ .func = @ptrCast(&makeBundle), .ptr = display });
    }

    display.updateSystemTheme();
    display.updateScreenMetrics(0);

    return display;
}

/// Return null to indicate any render driver. On Android, prefer vulkan
/// over opengl. This resolves the safe area bug on Samsung Galaxy S20+
fn pick_driver() [*c]const u8 {
    if (!builtin.abi.isAndroid()) return null;
    const count = sdl.SDL_GetNumRenderDrivers();
    var i: c_int = 0;
    while (i < count) : (i += 1) {
        const driver = sdl.SDL_GetRenderDriver(i).?;
        //const driver_name = std.mem.span(driver);
        if (std.mem.orderZ(u8, "vulkan", driver) == .eq)
            return driver;
    }
    return null;
}

pub fn setKeybinding(
    self: *Display,
    key: Key,
    callback: Entity.Callback,
) Allocator.Error!void {
    try self.keybindings.put(self.allocator, key, callback);
    trace("bind key {t} count={d}", .{ key, self.keybindings.count() });
}

/// Set the width and height of a window in _logical_ pixels.
pub fn setWindowSize(
    self: *Display,
    size: Size,
) void {
    info("setWindowSize {d}x{d} -> {d}x{d}", .{
        self.root.rect.width,
        self.root.rect.height,
        size.width,
        size.height,
    });
    _ = sdl.SDL_SetWindowSize(
        self.window,
        @as(c_int, @intFromFloat(size.width)),
        @as(c_int, @intFromFloat(size.height)),
    );
}

pub fn clearKeybinding(
    self: *Display,
    key: Key,
) Allocator.Error!void {
    try self.keybindings.remove(key);
}

/// Cleanup memory assocaited with this display. Not thread safe. Call from
/// main thread.
pub fn destroy(self: *Display) void {
    const gpa = self.allocator;

    self.animators.deinit(gpa);

    self.root.deinit(gpa, self);

    for (self.themes) |item| {
        item.* = undefined;
        gpa.destroy(item);
    }
    gpa.free(self.themes);

    self.bucket.deinit();

    for (self.fonts.items) |item| {
        item.cleanup(gpa);
    }
    self.fonts.deinit(gpa);

    var i = self.textures.iterator();
    while (i.next()) |x| {
        if (x.value_ptr.*.references > 0) {
            warn("texture was not deallocated. {f} has {d} references", .{
                base62.writer(u64, x.key_ptr.*),
                x.value_ptr.*.references,
            });
        }
        x.value_ptr.*.destroy(gpa);
    }
    self.textures.deinit(gpa);

    var a = self.audio_cache;
    while (a != null) {
        if (a.?.references > 0) {
            warn("audio file was not deallocated. {s} has {d} references", .{
                a.?.name,
                a.?.references,
            });
        }
        debug("free audio {s}", .{a.?.name});
        const next = a.?.next;
        a.?.destroy(gpa);
        a = next;
    }
    self.audio_cache = null;

    self.required_resource.deinit(gpa);
    self.resources.deinit();

    self.keybindings.deinit(gpa);
    self.translation.deinit(gpa);
    self.* = undefined;
    gpa.destroy(self);

    zstbi.deinit();
}

pub fn haptic_feedback_available(_: *Display) bool {
    return builtin.os.tag == .ios;
}

// https://developer.apple.com/documentation/uikit/uiimpactfeedbackgenerator/feedbackstyle?language=objc
const UIImpactFeedbackStyle = enum(isize) {
    UIImpactFeedbackStyleLight = 0,
    UIImpactFeedbackStyleMedium = 1,
    UIImpactFeedbackStyleHeavy = 2,
    UIImpactFeedbackStyleSoft = 3,
    UIImpactFeedbackStyleRigid = 4,
};

const objcObj = if (builtin.os.tag == .ios) @import("objc").Object else void;

var ios_haptic_soft: ?objcObj = null;
var ios_haptic_heavy: ?objcObj = null;

/// Vibrate for `duration` milliseconds.
///
/// UIImpactFeedbackGenerator *impactFeedBack = [[UIImpactFeedbackGenerator alloc]
///                                               initWithStyle:UIImpactFeedbackStyleHeavy];
/// [impactFeedBack prepare];
/// [impactFeedBack impactOccurred];
pub fn haptic_feedback(_: *Display, duration: u16) void {
    if (builtin.os.tag != .ios) return;

    const objc = @import("objc");
    const value: UIImpactFeedbackStyle = switch (duration) {
        0...100 => .UIImpactFeedbackStyleLight,
        //101...100 => .UIImpactFeedbackStyleMedium,
        //101...150 => .UIImpactFeedbackStyleHeavy,
        //else => .UIImpactFeedbackStyleRigid,
        else => .UIImpactFeedbackStyleRigid,
    };

    if (ios_haptic_soft == null) {
        const UIImpactFeedbackGenerator = objc.getClass("UIImpactFeedbackGenerator") orelse {
            notice("ios objc bridge failed on UIImpactFeedbackGenerator", .{});
            return;
        };
        ios_haptic_soft = UIImpactFeedbackGenerator.msgSend(objc.Object, "alloc", .{});
        //defer obj.msgSend(void, "dealloc", .{});
        _ = ios_haptic_soft.?.msgSend(
            objc.Object,
            "initWithStyle:",
            .{@as(isize, @backingInt(value))},
        );
    }

    if (ios_haptic_heavy == null) {
        const UIImpactFeedbackGenerator = objc.getClass("UIImpactFeedbackGenerator") orelse {
            notice("ios objc bridge failed on UIImpactFeedbackGenerator", .{});
            return;
        };
        ios_haptic_heavy = UIImpactFeedbackGenerator.msgSend(objc.Object, "alloc", .{});
        //defer obj.msgSend(void, "dealloc", .{});
        _ = ios_haptic_heavy.?.msgSend(
            objc.Object,
            "initWithStyle:",
            .{@as(isize, @backingInt(value))},
        );
    }

    // If you know in advance, calling `prepare` _before_ `impactOccurred`
    // can speed up haptic responsiveness. Calling `prepare` at the same time
    // as`impactOccurred` does nothing.
    //_ = i.msgSend(void, objc.Sel.registerName("prepare"), .{});

    if (value == .UIImpactFeedbackStyleSoft) {
        _ = ios_haptic_soft.?.msgSend(void, "impactOccurred", .{});
    } else {
        _ = ios_haptic_heavy.?.msgSend(void, "impactOccurred", .{});
    }
}

/// Check that a theme name is a valid theme name. Return a stack
/// allocated string version of the name.
pub fn validate_theme(display: *Display, name: []const u8) []const u8 {
    for (display.themes) |theme| {
        if (std.ascii.eqlIgnoreCase(theme.tag, name)) {
            return theme.tag;
        }
    }
    return "";
}

/// Change the theme. If the theme name is not valid, or empty
/// use the system preference.
pub fn setTheme(self: *Display, name: []const u8) Allocator.Error!bool {
    for (self.themes) |theme| {
        if (std.ascii.eqlIgnoreCase(theme.tag, name)) {
            if (self.theme != theme) {
                self.theme = theme;
                try self.theme_change.call(self);
                return true;
            }
            return true;
        }
    }
    const update = switch (sdl.SDL_GetSystemTheme()) {
        sdl.SDL_SYSTEM_THEME_DARK => self.themes[0],
        sdl.SDL_SYSTEM_THEME_LIGHT => self.themes[3],
        else => self.themes[3],
    };
    if (update != self.theme) {
        self.theme = update;
        try self.theme_change.call(self);
    }

    return name.len == 0 or std.ascii.eqlIgnoreCase(name, "default");
}

pub const SystemTheme = enum { light, dark };

pub fn systemTheme(_: *Display) SystemTheme {
    return switch (sdl.SDL_GetSystemTheme()) {
        sdl.SDL_SYSTEM_THEME_DARK => .dark,
        sdl.SDL_SYSTEM_THEME_LIGHT => .light,
        sdl.SDL_SYSTEM_THEME_UNKNOWN => .light,
        else => .light,
    };
}

/// On initialisation, the display reads the users OS light/dark
/// theme preference.
pub fn updateSystemTheme(self: *Display) void {
    self.theme = switch (sdl.SDL_GetSystemTheme()) {
        sdl.SDL_SYSTEM_THEME_DARK => self.themes[0],
        sdl.SDL_SYSTEM_THEME_LIGHT => self.themes[3],
        sdl.SDL_SYSTEM_THEME_UNKNOWN => self.themes[3],
        else => self.themes[3],
    };
    self.theme_change.call(self) catch {};
}

/// Return the top level panel with the requested name.
pub fn getPanel(self: *Display, name: []const u8) ?*Entity {
    for (self.root.type.panel.children.items) |item| {
        if (item.type != .panel) {
            continue;
        }
        if (std.mem.eql(u8, name, item.name)) {
            return item;
        }
    }
    return null;
}

/// Swtich which "choosable" panel is the currently visible panel.
/// `not_choosable` panels can not be chosen because they are always visible
/// and not part of the choosable set.
pub fn choosePanel(
    self: *Display,
    name: []const u8,
    event: *const Event,
) Allocator.Error!void {
    const old_panel = self.currentPanel();

    var found: ?*Entity = null;

    for (self.root.type.panel.children.items) |item| {
        const panel = if (item.type == .panel) item.type.panel else continue;
        if (panel.choosable == .unspecified)
            warn("Top level panel '{s}' is neither {t} nor {t}", .{
                item.name,
                Entity.Panel.Choosable.choosable,
                Entity.Panel.Choosable.not_choosable,
            });

        if (std.mem.eql(u8, name, item.name)) {
            if (panel.choosable == .not_choosable) {
                warn("ignoring choice of {t} panel '{s}'", .{
                    Entity.Panel.Choosable.not_choosable,
                    name,
                });
                continue;
            }
            if (item.visible != .visible) {
                if (old_panel) |old| {
                    info("choose panel. {s} -> {s}", .{ old.name, name });
                } else {
                    info("choose panel. ___ -> {s}", .{name});
                }
                try item.setVisibility(self, .visible);
                if (item.on_resized.call(self, item)) {
                    self.need_relayout = true;
                }
                self.on_panel_change.call(self, old_panel, item) catch |e| {
                    trace("panel handler error. to {s} {any}", .{ item.name, e });
                };
            }
        } else {
            // Other panels not matching `name` are hidden.
            if (item.visible != .hidden) {
                debug("choosePanel({s}) hiding panel {s}.", .{ name, item.name });
                try item.setVisibility(self, .hidden);
            }
        }
        found = item;
    }
    if (self.selected) |selected| {
        selected.deselected(self, event);
    }
    self.updateScreenMetrics(0);
    if (found == null) {
        warn("choosePanel() did not find panel. name={s}", .{name});
    } else {
        self.boundScrollerPanels(found.?, false);
    }
}

fn boundScrollerPanels(self: *Display, entity: *Entity, relayout_done: bool) void {
    if (entity.type != .panel) return;
    var did_relayout = relayout_done;
    const panel = &entity.type.panel;

    if (panel.scrollable.scroll.x or panel.scrollable.scroll.y)
        debug(" bound check on scroller: {s} {t} align={t}  offset={d}x{d}", .{
            entity.name,
            entity.type,
            entity.child_align.x,
            entity.offset.x,
            entity.offset.y,
        });

    if (panel.scrollable.scroll.x) {
        if (!relayout_done) {
            //self.relayout();
            did_relayout = true;
        }
        // panel=500, screen=100  panel-screen=400 - Allow up to 400 pixels
        const max_offset = @max(0, panel.scrollable.size.width - entity.rect.width);
        // panel=500, screen=100 screen-panel=400 - Allow down to -400 pixels
        const min_offset = @max(0, entity.rect.width - panel.scrollable.size.width);
        debug("    bound check {s} {t} - screen_width={d} needed_width={d} clamp={d}-{d}-{d}", .{
            entity.name,
            entity.child_align.x,
            entity.rect.width,
            panel.scrollable.size.width,
            min_offset,
            entity.offset.x,
            max_offset,
        });
        const update = clamp(min_offset, entity.offset.x, max_offset);
        if (entity.offset.x != update) {
            warn("patched {s} x offset {d} => {d}", .{ entity.name, entity.offset.x, update });
            entity.offset.x = update;
        } else {
            debug("scroller {s} x in bounds {d}-{d}-{d}", .{ entity.name, min_offset, entity.offset.x, max_offset });
        }
    }

    if (panel.scrollable.scroll.y) {
        if (!relayout_done) {
            //self.relayout();
            did_relayout = true;
        }
        const max_y = -panel.scrollable.size.height + entity.rect.height;
        if (entity.offset.y < max_y) {
            warn("patched {s} y offset {d} => {d}", .{ entity.name, entity.offset.y, max_y });
            entity.offset.y = max_y;
        } else {
            debug("scroller {s} y offset {d} is in {d}", .{ entity.name, entity.offset.y, max_y });
        }
    }

    for (entity.type.panel.children.items) |child| {
        if (child.type == .panel) {
            self.boundScrollerPanels(child, relayout_done);
        }
    }
}

/// Get the name of the currently visible panel also has the `choosable` flag.
/// `not_choosable` panels are not selectable and thus cant become the
/// "current" panel.
pub fn currentPanel(self: *Display) ?*Entity {
    if (builtin.mode == .debug) {
        if (self.root.type != .panel) {
            err("root panel is {t}, which is not a panel", .{self.root.type});
            return null;
        }
    }

    for (self.root.type.panel.children.items) |item| {
        if (item.type != .panel) {
            err("root panel contains {t} which is not a panel", .{item.type});
            continue;
        }
        if (item.type.panel.choosable != .choosable) continue;
        if (item.visible == .visible) return item;
    }
    trace("currentPanel() did not find panel.", .{});
    return null;
}

/// Do a draw, but dont block to wait for events. Use to ensure the
/// window starts being drawn wile starting the app.
pub fn initial_draw(display: *Display) !void {
    _ = sdl.SDL_SetRenderDrawColor(
        display.renderer,
        display.theme.background_colour.r,
        display.theme.background_colour.g,
        display.theme.background_colour.b,
        255,
    );
    _ = sdl.SDL_RenderClear(display.renderer);
    // Commit everything to the display
    _ = sdl.SDL_RenderPresent(display.renderer);

    display.need_relayout = true;

    // Update and draw all entities
    try display.draw();
}

/// Apply the relayout algorithm to the currently visible root
/// panels/scenes, descending down to each child in the tree.
///
/// If any entity has an on_resized handler, and that handler
/// returns `true` indicating that the entity size was manually
/// changed in some way. If one entity changes its size, the
/// relayout must be completely redone. i.e. If an entity changes
/// size, its parent and or child entities may all be impacted.
///
/// if an entity continually returns `on_resized` = `true` then an
/// infinite loop will occur. on_resized=true should be used with
/// caution.
pub fn relayout(display: *Display) void {
    display.relayoutCount(0);
}

pub fn relayoutCount(display: *Display, count: u8) void {
    if (display.need_relayout == false) return;

    if (count == 20) {
        err("aborting relayout loop", .{});
        return;
    }

    display.need_relayout = false;

    display.root.type.panel.layout(display, &display.root);
    //    const child_resized = display.propagateResizeEvent(&display.root);
}

pub fn setLanguage(self: *Display, language: Lang) !void {
    if (language == self.current_language) {
        debug("setLanguage({s}) unchanged.", .{@tagName(self.current_language)});
        return;
    }
    debug("setLanguage() {s} => {s}.", .{
        @tagName(self.current_language),
        @tagName(language),
    });
    self.current_language = language;
    self.translation.setLanguage(language);
    for (self.root.type.panel.children.items) |item| {
        switch (item.type) {
            .label => try item.language_changed(self, language),
            .checkbox => try item.language_changed(self, language),
            .button => try item.language_changed(self, language),
            .panel => try item.language_changed(self, language),
            else => {},
        }
    }
    self.need_relayout = true;
}

/// Update and draw all entities on the display.
pub fn draw(display: *Display) Allocator.Error!void {
    const now = std.Io.Timestamp.now(display.io, .real).toMilliseconds();
    display.last_delta = now - display.last_draw;
    display.last_draw = now;
    var i: usize = 0;
    while (i < display.animators.items.len) {
        const animator = &display.animators.items[i];
        const completed = try animator.animate(now);
        if (completed) {
            trace("animate {t}-{t} complete for {s} start={d} end={d}", .{
                animator.mode,
                animator.movement,
                animator.target.name,
                animator.internal.start_time,
                animator.internal.end_time,
            });
            if (animator.mode == .visibility) {
                try animator.target.setVisibility(display, animator.mode.visibility.end);
            }
            try animator.on_end.call(display, animator.target);
            _ = display.animators.swapRemove(i);
            //display.dumpAnimators();
        } else {
            i += 1;
        }
        // TODO: relayout is not always needed
        display.need_relayout = true;
    }

    // Step 1: Clear the background
    _ = sdl.SDL_SetRenderDrawColor(
        display.renderer,
        display.theme.background_colour.r,
        display.theme.background_colour.g,
        display.theme.background_colour.b,
        255,
    );
    _ = sdl.SDL_RenderClear(display.renderer);

    // Step 2: Update and draw all entities to the screen
    display.root.update(display);
    display.relayout();
    display.root.draw(display, .{ .x = 0, .y = 0 }, null);

    // Step 3: Send everything to the display.
    _ = sdl.SDL_RenderPresent(display.renderer);
}

/// Set a default font for all languages on startup with lang=`.unknown`
/// then set a default font for a specific individual language, i.e.
/// lang=`.english`.
pub fn setDefaultFont(
    self: *Display,
    name: []const u8,
    lang: praxis.Lang,
    config: Font.Config,
) Error!void {
    const font_info = self.loadFontResource(name, config) catch |e| {
        err("Failed to find font resource: {q}", .{name});
        return e;
    };
    try self.required_resource.put(self.allocator, font_info.resource.uid, font_info.resource);
    defer removeFontFromList(self.allocator, &self.fonts, font_info);

    // When the very first font is loaded, grab it
    // for the font language map.
    if (self.fonts.items.len <= 1) {
        self.font.chinese = font_info.clone();
        self.font.default = font_info.clone();
        self.font.english = font_info.clone();
        self.font.greek = font_info.clone();
        self.font.korean = font_info.clone();
    }

    switch (lang) {
        .chinese => {
            removeFontFromList(self.allocator, &self.fonts, self.font.chinese);
            self.font.chinese = font_info.clone();
        },
        .english => {
            removeFontFromList(self.allocator, &self.fonts, self.font.english);
            self.font.english = font_info.clone();
        },
        .unknown => {
            removeFontFromList(self.allocator, &self.fonts, self.font.default);
            self.font.default = font_info.clone();
        },
        .greek => {
            removeFontFromList(self.allocator, &self.fonts, self.font.greek);
            self.font.greek = font_info.clone();
        },
        .korean => {
            removeFontFromList(self.allocator, &self.fonts, self.font.korean);
            self.font.korean = font_info.clone();
        },
        else => {
            err("Language {t} not supported", .{lang});
        },
    }
}

fn removeFontFromList(allocator: Allocator, list: *ArrayList(*Font), item: *Font) void {
    for (0..list.items.len) |i| {
        if (list.items[i] == item) {
            if (list.items[i].release(allocator)) {
                _ = list.*.swapRemove(i);
                return;
            }
        }
    }
}

/// Load and associate a font file with a font name. Use `Font.release()`
/// when this record is no loger needed, or `Font.clone()` to indicate
/// multiple interests retaining this Font.
pub fn loadFontResource(
    self: *Display,
    name: []const u8,
    config: Font.Config,
) Error!*Font {
    assert(self.display_scale > 0);

    for (self.fonts.items) |font| {
        if (std.mem.eql(u8, name, font.name))
            return font.clone();
    }

    const resource = try self.resources.lookupNewest(name, .font) orelse return error.ResourceNotFound;
    const font_buffer = try self.resources.read(self.allocator, self.io, resource);

    const font = try Font.create(
        self.allocator,
        name,
        font_buffer,
        resource,
        @as(u8, @intFromFloat(TextSize.normal.size())),
        config,
    );
    errdefer _ = font.release(self.allocator);
    try self.fonts.append(self.allocator, font.clone());

    return font;
}

/// Load image data from a resource bucket into a `si` SurfaceInfo
/// struct.
fn loadImage(
    self: *Display,
    bucket: *Resources,
    resource: *Resource,
    si: *SurfaceInfo,
) (Error || Allocator.Error)!void {
    si.buffer = bucket.read(self.allocator, self.io, resource) catch |f| {
        err("loadResourceSdl failed: {t}", .{f});
        return;
    };
    errdefer self.allocator.free(si.buffer);

    si.img = zstbi.Image.loadFromMemory(si.buffer, 4) catch |e| {
        if (e == error.OutOfMemory) return error.OutOfMemory;
        err("loadImage loadFromMemory failed to load resource {f} '{s}'", .{
            base62.writer(u64, resource.uid),
            if (resource.sentences.items.len > 0) resource.sentences.items[0] else "",
        });
        return error.UnknownImageFormat;
    };
    errdefer si.img.deinit(self.gpa);

    const sdl_format: sdl.SDL_PixelFormat = sdl.SDL_PIXELFORMAT_RGBA32;
    const row_size: c_int = @intCast(si.img.width * 4);

    si.surface = sdl.SDL_CreateSurfaceFrom(
        @intCast(si.img.width),
        @intCast(si.img.height),
        sdl_format,
        si.img.data.ptr,
        row_size,
    );
}

/// Add an animator that points to a currently active/valid entity.
/// The entity must not be destroyed for the lifetime of the animation.
pub inline fn addAnimator(
    self: *Display,
    animator: Animator,
) Allocator.Error!void {
    try self.animators.append(self.allocator, animator);
    self.animators.items[self.animators.items.len - 1].setup();
    //self.dumpAnimators();
}

/// Check if an Entity is currently in animation
pub inline fn isAnimating(
    self: *Display,
    entity: *Entity,
) bool {
    for (self.animators.items) |*a|
        if (a.target == entity)
            return true;
    return false;
}

/// Place a text string onto the user devices clipboard.
pub fn copyToClipboard(_: *Display, text: []const u8) void {
    _ = sdl.SDL_SetClipboardText(text.ptr);
}

/// List all of the animators currently in progress.
pub fn dumpAnimators(self: *Display) void {
    info("---", .{});
    for (self.animators.items, 0..) |*animator, i| {
        info("{d}: {s} {t} {t}", .{ i, animator.target.name, animator.mode, animator.movement });
    }
    info("---", .{});
}

/// Attach a child entity to the main display panel (root) entity. The
/// main display panel should only contain panels as children
pub inline fn addPanel(
    self: *Display,
    item: Entity,
) Error!*Entity {
    if (item.type != .panel) {
        warn("addPanel requires a panel entity, not {s} {s}", .{
            @tagName(item.type),
            item.name,
        });
        return Error.RootAcceptsPanelsOnly;
    }

    if (self.fonts.items.len == 0) {
        warn("addPanel '{s}' called before setDefaultFont.", .{item.name});
    }
    if (item.visible != .hidden) self.need_relayout = true;

    return self.root.add(item, self);
}

/// Attach a child entity to the main display panel (root) entity. The
/// main display panel should only contain panels as children
pub inline fn appendPanel(
    self: *Display,
    data: []const u8,
    HandlerType: type,
    handler: *HandlerType,
) Error!*Entity {
    var token: Token = try .init(data);

    if (token.tag == .eof) return Error.UnexpectedToken;

    const result = EntityParser.readEntityTokens(
        self.allocator,
        &token,
        HandlerType,
        handler,
        TextSize.pixels,
    ) catch |e| {
        var slice = data;
        if (data.len > 60) slice = data[0..60];
        err("Failed to append panel to root. {t}. '{s}...'", .{ e, slice });
        return Error.UnexpectedToken;
    };
    const child = result orelse return Error.UnexpectedToken;
    errdefer child.destroy(self);

    if (child.type != .panel) {
        warn("addPanel requires a panel entity, not {s} {s}", .{
            @tagName(child.type),
            child.name,
        });
        return Error.RootAcceptsPanelsOnly;
    }
    if (child.type.panel.choosable == .unspecified)
        warn("Top level panel '{s}' is neither {t} nor {t}", .{
            child.name,
            Entity.Panel.Choosable.choosable,
            Entity.Panel.Choosable.not_choosable,
        });

    try Entity.postAppend(self, child);
    try self.root.type.panel.children.append(self.allocator, child);

    if (child.visible != .hidden)
        self.need_relayout = true;

    if (self.fonts.items.len == 0) {
        warn("appendPanel '{s}' called before setDefaultFont.", .{child.name});
    }

    return child;
}

/// A texture resource may be referenced by multiple on screen
/// entities. This releases a texture, only when all references to
/// a texture no longer exist.
pub fn releaseTextureResource(
    self: *Display,
    ti: *Texture,
) error{Canceled}!void {
    try self.textures_lock.lock(self.io);
    defer self.textures_lock.unlock(self.io);

    if (ti.references == 0) {
        err("Attempt to release resource with no references", .{});
        return;
    }
    ti.references -= 1;
    if (ti.references != 0) {
        if (ti.references < 0) {
            err("free texture \"{f}\" (duplicate free)", .{base62.writer(u64, ti.uid)});
        } else {
            trace("free texture \"{f}\" (not yet {d})", .{ base62.writer(u64, ti.uid), ti.references });
        }
        return;
    }
    trace("free texture \"{f}\" (now)", .{base62.writer(u64, ti.uid)});
    _ = self.textures.remove(ti.uid);
    ti.destroy(self.allocator);
}

/// A texture resource may be referenced by multiple on screen
/// entities. This releases a texture, only when all references to
/// a texture no longer exist.
pub fn releaseAudioResource(
    self: *Display,
    ai: *Audio,
) error{Canceled}!void {
    try self.audio_cache_lock.lock(self.io);
    defer self.audio_cache_lock.unlock(self.io);

    if (ai.references == 0)
        err("Attempt to release resource with no references", .{})
    else {
        debug("free audio \"{s}\" ref={d}->{d}", .{
            ai.name,
            ai.references,
            ai.references - 1,
        });
        ai.references -= 1;
    }

    if (ai.references > 0) {
        trace("free audio \"{s}\" (not yet {d})", .{ ai.name, ai.references });
        return;
    } else {
        trace("free audio \"{s}\" (now)", .{ai.name});
    }

    if (ai.previous == null) {
        // `ai` is the head item, so we are removing the head.
        self.audio_cache = ai.next;
        // If there was a second item, it now has no previous item.
        if (self.audio_cache != null)
            self.audio_cache.?.previous = null;
    } else {
        ai.previous.?.next = ai.next;
        if (ai.next != null) {
            ai.next.?.previous = ai.previous;
        }
    }

    ai.destroy(self.allocator);
}

/// Add a named resource to the list of resources needed in the
/// app resource bundle.
pub inline fn requireResourceRecord(
    self: *Display,
    name: []const u8,
    category: Resources.SearchCategory,
) Error!void {
    const resource = try self.resources.lookupRandom(name, category);
    if (resource == null) {
        err("missing {t} file named \"{s}\" not found.", .{
            category,
            name,
        });
        return;
    }
    try self.required_resource.put(
        self.allocator,
        resource.?.uid,
        resource.?,
    );
    trace("required {t} file named \"{s}\" uid={d}. count={d}", .{
        category,
        name,
        resource.?.uid,
        self.required_resource.count(),
    });
}

/// Load an image from the default resource bundle.
pub inline fn requireImage(
    self: *Display,
    name: []const u8,
) Error!?*Texture {
    const texture = try self.loadBundleTexture(&self.resources, name);
    if (texture != null)
        try self.required_resource.put(
            self.allocator,
            texture.?.resource.uid,
            texture.?.resource,
        );
    return texture;
}

/// Load an image from a specific resource bundle.
pub fn loadBundleTexture(
    self: *Display,
    bundle: *Resources,
    name: []const u8,
) Error!?*Texture {
    if (name.len == 0) return null;

    // Get a resource UID that matches the requested file/resource name.
    var start = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
    const resource = try bundle.lookupRandom(name, .image);
    if (resource == null) {
        var buffer: [20]*Resource = undefined;
        const list = try bundle.lookup(name, .image, .exact, &buffer);
        for (list) |item| {
            info("found none, but found {f} {t} {s}", .{
                base62.writer(u64, item.uid),
                item.resource,
                item.sentences.items[0],
            });
        }
        return null;
    }

    {
        // If resource uid was already loaded and cached, just return it.
        try self.textures_lock.lockShared(self.io);
        defer self.textures_lock.unlockShared(self.io);

        if (self.textures.get(resource.?.uid)) |texture| {
            //trace("cache hit looking up {s} with uid {d}", .{ name, resource.?.uid });
            texture.references += 1;
            return texture;
        }
    }

    // Load the image data and decompress it under no lock.
    var end = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
    //trace("search image named \"{s}\" in {d}ms", .{ name, end - start });
    start = end;

    var si: SurfaceInfo = undefined;
    try self.loadImage(bundle, resource.?, &si);
    defer si.deinit(self.allocator);
    end = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
    //trace("made surface named \"{s}\" in {d}ms", .{ name, end - start });

    {
        // Only one thread at a time can register/cache this image texture.
        try self.textures_lock.lock(self.io);
        defer self.textures_lock.unlock(self.io);

        const entity = try self.textures.getOrPut(self.allocator, resource.?.uid);
        if (entity.found_existing) {
            // Oops, another thread beat us.
            entity.value_ptr.*.references += 1;
            return entity.value_ptr.*;
        }

        start = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
        const texture = sdl.SDL_CreateTextureFromSurface(self.renderer, si.surface);
        end = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
        trace("sdl create texture in {d}ms", .{end - start});

        entity.value_ptr.* = try Texture.create(self.allocator, resource.?.uid, texture, resource.?);
        entity.value_ptr.*.references += 1;
        return entity.value_ptr.*;
    }
}

/// Load an image from the formatted_default resource bundle.
pub inline fn playResource(
    self: *Display,
    io: std.Io,
    name: []const u8,
    retain: Audio.Retain,
    volume: f32,
    callback: ?Audio.Callback,
) Error!?*Audio {
    return self.playBundleResource(
        io,
        &self.resources,
        name,
        retain,
        volume,
        callback,
    );
}

/// Load an image from a specific resource bundle.
pub fn stopAllAudio(
    self: *Display,
    fade_out_ms: i64,
) Error!void {
    _ = mixer.MIX_StopAllTracks(self.mix, fade_out_ms);
}

/// Load an audio resource from the cache. Returns null if resource not found.
pub fn getAudioInCache(self: *Display, name: []const u8) error{Canceled}!?*Audio {
    try self.audio_cache_lock.lockShared(self.io);
    defer self.audio_cache_lock.unlockShared(self.io);
    return self.findAudioInCache(name);
}

/// Non threadsafe version of getAudioInCache
fn findAudioInCache(self: *Display, name: []const u8) ?*Audio {
    var item = self.audio_cache;
    while (item != null) : (item = item.?.next) {
        if (std.mem.eql(u8, name, item.?.name)) {
            return item;
        }
    }
    return null;
}

/// Load an image from a specific resource bundle.
pub fn playBundleResource(
    self: *Display,
    io: std.Io,
    bundle: *Resources,
    name: []const u8,
    retain: Audio.Retain,
    volume: f32,
    callback: ?Audio.Callback,
) Error!?*Audio {
    if (name.len == 0) {
        err("play_bundle_resource(\"{s}\") resource name empty", .{name});
        return null;
    }

    // Load audio from memory cache if possible
    var item: ?*Audio = null;
    if (try self.getAudioInCache(name)) |ai| {
        // Audio already in memory cache
        debug("cache hit on audio named \"{s}\" (pre ref count={d})", .{ name, ai.references });
        item = ai;
    } else {
        // Load audio from resource bundle
        var start = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
        const resource = try bundle.lookupRandom(name, .audio);
        if (resource == null) {
            err("search audio named \"{s}\" not found.", .{name});
            return null;
        }
        var end = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
        debug("search audio named \"{s}\" in {d}ms", .{ name, end - start });

        start = end;
        const audio = bundle.read(self.allocator, io, resource.?) catch |f| {
            err("loadResourceSdl failed: {t}", .{f});
            return null;
        };
        errdefer self.allocator.free(audio);
        end = std.Io.Timestamp.now(self.io, .real).toMilliseconds();

        debug("read audio named \"{s}\" size {d} in {d}ms", .{
            name,
            audio.len,
            end - start,
        });

        { // Add the just loaded audio into the audio cache.
            try self.audio_cache_lock.lock(self.io);
            defer self.audio_cache_lock.unlock(self.io);

            if (self.findAudioInCache(name)) |ai| {
                // Oops, another thread beat us to adding this to the cache.
                item = ai;
                debug("cache hit on audio named \"{s}\" (pre ref count={d})", .{ name, ai.references });
            } else {
                const ai = try Audio.create(self.allocator, name, audio, retain);
                ai.resource = resource;
                ai.next = self.audio_cache;
                if (ai.next != null) ai.next.?.previous = ai;
                ai.previous = null;
                self.audio_cache = ai;
                item = ai;
            }
        }
    }

    const amem = mixer.SDL_IOFromConstMem(item.?.audio.ptr, item.?.audio.len);
    const buff = mixer.MIX_LoadAudio_IO(self.mix, amem, true, true);
    if (buff == null) {
        err("loadaudio_io for \"{s}\" failed", .{name});
        return null;
    }

    const track = mixer.MIX_CreateTrack(self.mix);
    if (track == null) {
        err("create track for \"{s}\" failed", .{name});
        return null;
    }

    _ = mixer.MIX_SetTrackAudio(track, buff.?);
    _ = mixer.MIX_SetTrackGain(track, volume);

    // Connect the Audio object to a Progress callback function.
    const progress = try self.allocator.create(Audio.Progress);
    errdefer self.allocator.destroy(progress);
    progress.* = .{
        .gpa = self.allocator,
        .audio = item.?,
        .audio_cache = &self.audio_cache,
        .callback = callback,
    };
    item.?.references += 1;

    _ = mixer.MIX_SetTrackStoppedCallback(
        track,
        completedAudioPlayback,
        progress,
    );
    _ = mixer.MIX_PlayTrack(
        track,
        0, // used to request looping or play starting point
    );
    //_ = mixer.MIX_PlayAudio(self.mix, buff.?);

    return item;
}

/// Find the parent of a child entity. This is recursive and slow,
/// avoid where possible.
pub fn findParent(self: *Display, child: *Entity) ?*Entity {
    return self.findChildParent(&self.root, child);
}

fn findChildParent(self: *Display, parent: *Entity, child: *Entity) ?*Entity {
    for (parent.type.panel.children.items) |entity| {
        if (entity == child) return parent;
        if (entity.type == .panel) {
            if (self.findChildParent(entity, child)) |f| return f;
        }
    }
    return null;
}

/// The `target` entity has an x/y position on screen, but the x/y
/// position may have been translated by one or more scroll panels.
/// If the `target` is visible, this will return the real physical
/// coordinates of `target`.
pub fn findParentOffset(
    self: *Display,
    target: *Entity,
    parent_offset: Vector,
) ?Vector {
    return self.findEntityParentOffset(&self.root, target, parent_offset);
}

fn findEntityParentOffset(
    self: *Display,
    parent: *Entity,
    target: *Entity,
    parent_offset: Vector,
) ?Vector {
    std.debug.assert(parent.type == .panel);
    for (parent.type.panel.children.items) |child| {
        if (child == target)
            return parent_offset.add(parent.offset);
        if (child.type == .panel and (child.visible == .visible or child.visible == .culled))
            if (self.findEntityParentOffset(child, target, parent_offset.add(parent.offset))) |offset|
                return offset;
    }
    return null;
}

/// Return true if visible, return false if not visible, or null
/// if entity not found inside _visible_ tree.
pub fn isVisibleInTree(
    parent: *Entity,
    target: *Entity,
) ?bool {
    trace("checking if {s} is visible in {s}", .{ target.name, parent.name });
    for (parent.type.panel.children.items) |child| {
        if (child == target) return child.visible == .visible;
        if (child.visible != .visible and child.visible != .culled) continue;
        if (child.type == .panel)
            if (isVisibleInTree(child, target)) |value|
                return value;
    }
    return null;
}

/// Move the cursor to the first selectable entity in the Entity tree.
/// Note that the first selectable entity in the tree might not be the
/// top/left most enity visually drawn on the screen.
pub fn selectFirstEntity(
    self: *Display,
    entities: []*Entity,
    event: *const Event,
) bool {
    for (entities) |item| {
        if (item.visible != .visible) continue;

        if (item.type == .panel) {
            if (self.selectFirstEntity(
                item.type.panel.children.items,
                event,
            ))
                return true;

            if (item.type.panel.on_ui_event.func == null and
                item.type.panel.on_pressed.func == null)
                continue;
        }
        if (item.focus == .never_focus or item.focus == .unspecified)
            continue;

        if (item.focus == .accessibility_focus and self.blind_accessibility == false)
            continue;

        item.selected(self, event);
        return true;
    }
    return false;
}

const SelectState = enum(u2) {
    no_selectable_items,
    has_selectable_item,
    found_currently_selected_item,
    selected_item,
};

/// Move the cursor from the currently selected entity in the entity
/// to the next selectable entity in the entity tree.
/// Note that next selectable entity in the entity tree might not be
/// not the entity visually located to the right of the current entity.
pub fn selectNextEntity(self: *Display, event: *const Event) void {
    trace("selectNextEntity() find next entity", .{});
    var state = SelectState.no_selectable_items;
    var previous: ?*Entity = null;
    const item = self.do_selectNextEntity(
        self.root.type.panel.children.items,
        &state,
        &previous,
    );
    if (item) |found| {
        found.selected(self, event);
        return;
    }
    if (state == .has_selectable_item or state == .found_currently_selected_item) {
        _ = self.selectFirstEntity(
            self.root.type.panel.children.items,
            event,
        );
    } else {
        debug("selectNextEntity() no entity found. {s}", .{@tagName(state)});
    }
}

/// Move the cursor to the previously selectable entity in the entity
/// tree. Note that the previously selectable entity might not
/// correspond to the entity visually located to the left of the
/// current entity.
pub fn selectPreviousEntity(
    self: *Display,
    event: *const Event,
) void {
    trace("selectPreviousEntity() find previous entity", .{});
    var state = SelectState.no_selectable_items;
    var previous: ?*Entity = null;
    _ = self.do_selectNextEntity(self.root.type.panel.children.items, &state, &previous);
    if (previous) |found| {
        found.selected(self, event);
        return;
    }
    if (state == .has_selectable_item or state == .found_currently_selected_item) {
        _ = self.selectFirstEntity(
            self.root.type.panel.children.items,
            event,
        );
    } else {
        debug("selectNextEntity() no entity found. {s}", .{@tagName(state)});
    }
}

fn do_selectNextEntity(
    self: *Display,
    entities: []*Entity,
    state: *SelectState,
    previous: *?*Entity,
) ?*Entity {
    for (entities) |item| {
        trace("search: {s} inspect {s}/{s}/{s}", .{
            @tagName(state.*),
            @tagName(item.type),
            @tagName(item.focus),
            item.name,
        });
        if (item.visible != .visible) {
            trace("     skip not visible {s}/{s}", .{ @tagName(item.type), item.name });
            continue;
        }
        if (item.type == .panel) {
            if (self.do_selectNextEntity(item.type.panel.children.items, state, previous)) |found| {
                return found;
            }
            if (!item.type.panel.clickable()) continue;
        }
        if (item.focus == .never_focus or item.focus == .unspecified)
            continue;

        if (item.focus == .accessibility_focus) {
            if (self.blind_accessibility == false) {
                trace("     skip no accessibility {s}/{s}", .{ @tagName(item.type), item.name });
                continue;
            }
            if (item.type == .label and item.type.label.translated.len == 0) {
                continue;
            }
        }

        // We found a selectable entity
        if (state.* == .no_selectable_items) {
            state.* = .has_selectable_item;
            //debug("    --> {any}\n", .{state.*});
        }
        if (state.* == .has_selectable_item) {
            if (item == self.selected) {
                state.* = .found_currently_selected_item;
                //debug("    --> {any}\n", .{state.*});
                continue;
            }
            previous.* = item;
            continue;
        }
        state.* = .selected_item;
        //debug("    --> {any}\n", .{state.*});
        return item;
    }
    return null;
}

/// Find the closest entity that is to the left of this entity.
pub fn selectLeftEntity(self: *Display, event: *const Event) void {
    var walker = EntityWalker.default;
    var chooser = EntityWalker.ClosestLeft.init(self);
    walker.walk(&self.root, self, &chooser, .{});
    if (walker.chosen) |entity| entity.selected(self, event);
}

/// Find the closest entity that is to the right of this entity.
pub fn selectRightEntity(self: *Display, event: *const Event) void {
    var walker = EntityWalker.default;
    var chooser = EntityWalker.ClosestRight.init(self);
    walker.walk(&self.root, self, &chooser, .{});
    if (walker.chosen) |entity| entity.selected(self, event);
}

/// Find the closest entity that is above this entity.
pub fn selectAboveEntity(self: *Display, event: *const Event) void {
    var walker = EntityWalker.default;
    var chooser = EntityWalker.ClosestAbove.init(self);
    walker.walk(&self.root, self, &chooser, .{});
    if (walker.chosen) |entity| entity.selected(self, event);
}

/// Find the closest entity that is below this entity.
pub fn selectBelowEntity(self: *Display, event: *const Event) void {
    var walker = EntityWalker.default;
    var chooser = EntityWalker.ClosestBelow.init(self);
    walker.walk(&self.root, self, &chooser, .{});
    if (walker.chosen) |entity| entity.selected(self, event);
}

/// Calls `checker.check()` on every entity to find a preferred
/// entity in the tree.
pub const EntityWalker = struct {
    chosen: ?*Entity = null,
    pub const default = EntityWalker{ .chosen = null };

    pub fn walk(
        self: *EntityWalker,
        entity: *Entity,
        display: *Display,
        checker: anytype,
        parent_offset: Vector,
    ) void {
        std.debug.assert(entity.type == .panel);

        // Search for potential closest items, along with their own
        // offsets being passed in
        for (entity.type.panel.children.items) |child| {
            if (child.isSelectable(display)) {
                trace("walk {s} {t} {t}", .{ child.name, child.type, child.visible });
                if (checker.choose(child, parent_offset))
                    self.chosen = child;
            }
            if (child.type == .panel and (child.visible == .visible or child.visible == .culled))
                self.walk(child, display, checker, parent_offset.add(child.offset));
        }
    }

    pub const ClosestLeft = struct {
        anchor: Vector,
        distance: f32,
        pub fn init(display: *Display) ClosestLeft {
            var anchor: Vector = if (display.selected) |s|
                .{ .x = s.rect.x, .y = s.rect.y + s.rect.height / 2 }
            else
                .{ .x = display.root.rect.width, .y = display.root.rect.height / 2 };

            if (display.selected) |selected| {
                if (display.findParentOffset(selected, .{})) |offset|
                    anchor = anchor.add(offset);
            }
            debug("ClosestLeft. window={d}x{d} anchor={d}x{d} entity={s}", .{
                display.root.rect.width,
                display.root.rect.height,
                anchor.x,
                anchor.y,
                if (display.selected) |s| s.name else "root",
            });
            return .{
                .anchor = anchor,
                .distance = std.math.floatMax(f32),
            };
        }
        pub fn choose(
            self: *ClosestLeft,
            option: *const Entity,
            parent_offset: Vector,
        ) bool {
            const position = option.rect.move(parent_offset);
            if (position.x + position.width > self.anchor.x) return false;
            const d = self.anchor.distance(.{
                .x = position.x + position.width,
                .y = position.y + position.height / 2,
            });
            trace("    {s} {t} {d}x{d} {d}x{d}  distance:{d}-{d}", .{ option.name, option.type, position.x, position.y, position.width, position.height, d, self.distance });
            if (d > self.distance) return false;
            self.distance = d;
            return true;
        }
    };

    pub const ClosestRight = struct {
        anchor: Vector,
        distance: f32,
        pub fn init(display: *Display) ClosestRight {
            var anchor: Vector = if (display.selected) |s|
                .{ .x = s.rect.x + s.rect.width, .y = s.rect.y + s.rect.height / 2 }
            else
                .{ .x = 0, .y = display.root.rect.height / 2 };

            if (display.selected) |selected| {
                if (display.findParentOffset(selected, .{})) |offset|
                    anchor = anchor.add(offset);
            }
            debug("ClosestRight. window={d}x{d} anchor={d}x{d} entity={s}", .{
                display.root.rect.width,
                display.root.rect.height,
                anchor.x,
                anchor.y,
                if (display.selected) |s| s.name else "root",
            });
            return .{
                .anchor = anchor,
                .distance = std.math.floatMax(f32),
            };
        }
        pub fn choose(self: *ClosestRight, option: *Entity, parent_offset: Vector) bool {
            const position = option.rect.move(parent_offset);
            if (position.x < self.anchor.x) return false;
            const d = self.anchor.distance(.{
                .x = position.x,
                .y = position.y + position.height / 2,
            });
            trace("    {s} {t} {d}x{d} {d}x{d}  distance:{d}-{d}", .{ option.name, option.type, position.x, position.y, position.width, position.height, d, self.distance });
            if (d > self.distance) return false;
            self.distance = d;
            return true;
        }
    };

    pub const ClosestAbove = struct {
        anchor: Vector,
        distance: f32,
        pub fn init(display: *Display) ClosestAbove {
            var anchor: Vector = if (display.selected) |s|
                .{ .x = s.rect.x + s.rect.width / 2, .y = s.rect.y }
            else
                .{ .x = display.root.rect.width / 2, .y = display.root.rect.height };

            if (display.selected) |selected| {
                if (display.findParentOffset(selected, .{})) |offset|
                    anchor = anchor.add(offset);
            }
            debug("ClosestAbove. window={d}x{d} anchor={d}x{d} entity={s}", .{
                display.root.rect.width,
                display.root.rect.height,
                anchor.x,
                anchor.y,
                if (display.selected) |s| s.name else "root",
            });
            return .{
                .anchor = anchor,
                .distance = std.math.floatMax(f32),
            };
        }
        pub fn choose(self: *ClosestAbove, option: *const Entity, parent_offset: Vector) bool {
            const position = option.rect.move(parent_offset);
            if (position.y + position.height > self.anchor.y) return false;
            const d = self.anchor.distance(.{
                .x = position.x + position.width / 2,
                .y = position.y + position.height,
            });
            trace("    {s} {t} {d}x{d} {d}x{d}  distance:{d}-{d}", .{ option.name, option.type, position.x, position.y, position.width, position.height, d, self.distance });
            if (d > self.distance) return false;
            self.distance = d;
            return true;
        }
    };

    pub const ClosestBelow = struct {
        anchor: Vector,
        distance: f32,
        pub fn init(display: *Display) ClosestBelow {
            var anchor: Vector = if (display.selected) |s|
                .{ .x = s.rect.x + s.rect.width / 2, .y = s.rect.y + s.rect.height }
            else
                .{ .x = display.root.rect.width / 2, .y = 0 };

            if (display.selected) |selected| {
                if (display.findParentOffset(selected, .{})) |offset|
                    anchor = anchor.add(offset);
            }
            debug("ClosestBelow. window={d}x{d} anchor={d}x{d} entity={s}", .{
                display.root.rect.width,
                display.root.rect.height,
                anchor.x,
                anchor.y,
                if (display.selected) |s| s.name else "root",
            });
            return .{
                .anchor = anchor,
                .distance = std.math.floatMax(f32),
            };
        }
        pub fn choose(self: *ClosestBelow, option: *Entity, parent_offset: Vector) bool {
            const position = option.rect.move(parent_offset);
            if (position.y < self.anchor.y) return false;
            const d = self.anchor.distance(.{
                .x = position.x + position.width / 2,
                .y = position.y,
            });
            trace("    {s} {t} {d}x{d} {d}x{d}  distance:{d}-{d}", .{ option.name, option.type, position.x, position.y, position.width, position.height, d, self.distance });
            if (d > self.distance) return false;
            self.distance = d;
            return true;
        }
    };
};

pub const FindQuery = enum {
    any,
    clickable,
    scrollable,
    clickable_or_scrollable,
};

// Find what entity appears directly under the cursor.
//
// Because the first entity in the entity list are drawn first,
// the first entities appear below entities later on in the list.
//
// When searching for buttons to click on, we are seeking the top
// most (last drawn) items.
//
// When searching for panels to grab and scroll with, we are seeking
// the panel surface under the button. We are seeking the bottom most
// (first drawn) items. (Because on mouse down is not a button click
// we dont need to handle this special case.)
pub fn findUnderCursor(
    display: *Display,
    entities: []*Entity,
    cursor: Vector,
    scroll_offset: Vector,
    comptime query: FindQuery,
) ?*Entity {

    // A tappable entity might be above a clickable entity. When
    // looking for a scrollable entity, remember the top most clickable
    // entity while searching underneath.
    var top_entity: ?*Entity = null;

    var i = entities.len;
    while (i > 0) : (i -= 1) {
        const item: *Entity = entities[i - 1];
        //debug("seek={s} visible={any} {s} {s}", .{ @tagName(query), entity.visible, @tagName(entity.type), entity.name });
        if (item.visible != .visible) continue;

        // If item is not under cursor, don't even look at
        // it. Panels are an exception to the rule.
        const is_under_cursor = item.atPoint(cursor, scroll_offset);
        if (!is_under_cursor and item.type != .panel) continue;

        //debug("under cursor {s}.{s}", .{ @tagName(item.type), item.name });
        if (item.type == .panel) {
            const so = scroll_offset.add(item.offset);
            if (display.findUnderCursor(item.type.panel.children.items, cursor, so, query)) |found| {
                return found;
            }
        }
        if (item.type == .text_area) {
            // Check if word is under cursor
            //const so = scroll_offset.add(item.offset);
            //item.type.text_area.findUnderCursor(so);
        }

        // This item is under the cursor
        if (query == .any) {
            // Search for any entity
            if (item.focus == .never_focus) continue;

            // Panels get special handling,
            if (item.type != .panel) return item;
            //if (item.type != .text_area) return item;

            if (is_under_cursor) {
                if (item.type.panel.clickable())
                    return item;

                if (item.type.panel.scrollable.scroll.x == true or item.type.panel.scrollable.scroll.y == true)
                    return item;
                //if (item.type.text_area.scrollable.scroll.x == true or item.type.text_area.scrollable.scroll.y == true)
                //    return item;
            }
        }

        if (query == .clickable or query == .clickable_or_scrollable) {
            if (item.focus != .never_focus) switch (item.type) {
                .text_input => return item,
                .button => |b| if (b.clickable()) {
                    if (query == .clickable) return item;
                    if (top_entity != null) top_entity = item;
                },
                .checkbox => |c| if (c.clickable()) {
                    if (query == .clickable) return item;
                    if (top_entity != null) top_entity = item;
                },
                .label => |l| if (l.clickable()) {
                    if (query == .clickable) return item;
                    if (top_entity != null) top_entity = item;
                },
                .text_area => |t| if (is_under_cursor and t.clickable()) {
                    if (query == .clickable) return item;
                    if (top_entity != null) top_entity = item;
                },
                .sprite => |s| if (s.clickable()) {
                    if (query == .clickable) return item;
                    if (top_entity != null) top_entity = item;
                },
                .panel => |p| if (is_under_cursor and p.clickable()) {
                    if (query == .clickable) return item;
                    if (top_entity != null) top_entity = item;
                },
                .particles, .rectangle, .progress_bar, .expander => {},
            };
        }
        if (query == .scrollable or query == .clickable_or_scrollable) {
            if (is_under_cursor) {
                if (item.type == .panel) {
                    if (item.type.panel.scrollable.scroll.x or item.type.panel.scrollable.scroll.y) {
                        return item;
                    }
                } else if (item.type == .text_area) {
                    if (item.type.text_area.scrollable.scroll.x or item.type.text_area.scrollable.scroll.y) {
                        return item;
                    }
                }
            }
        }
    }
    return top_entity;
}

/// Switch from the current theme to the next theme. This is a keypress
/// event handler that expects `display`, `entity` and `allocator`.
pub fn rotateTheme(
    self: *Display,
    _: *Display,
    _: *Entity,
    _: Allocator,
) void {
    if (!engine.gui_debug and builtin.mode != .debug) return;

    var index: usize = 0;

    // Find the current theme
    for (self.themes) |theme| {
        if (theme == self.theme) break;
        index += 1;
    }
    index += 1;
    if (index >= self.themes.len) {
        index = 0;
    }
    info("Change theme from {s} to {s}", .{ self.theme.tag, self.themes[index].tag });
    _ = self.setTheme(self.themes[index].tag) catch {};
}

/// Update the quit flag to indicate to the main loop that
/// it should exit after processing the current event.
pub fn endMainLoop(display: *Display) void {
    info("Ending main loop.", .{});
    display.state = .ending;
    display.shutdown_hook.call(display) catch {};
    display.stopAllAudio(0) catch {};
    mixer.MIX_DestroyMixer(display.mix);
    mixer.MIX_Quit();
    sdl.SDL_DestroyRenderer(display.renderer);
    sdl.SDL_DestroyWindow(display.window);
    sdl.SDL_Quit();
}

/// Draw all entities. Used in conjunction with SDL_AppIterate
pub fn iterate(display: *Display) !void {
    if (display.state == .running)
        try display.draw();
}

/// Enters the main run loop and only returns when quit has been
/// requested. Only used in conjunction with SDL_Main
pub fn main(display: *Display) !void {
    info("Main loop starting", .{});

    while (display.state == .running) {
        // Update and draw all entities
        try display.draw();

        // Handle any outstanding events on the event queue
        var e: sdl.SDL_Event = undefined;
        while (sdl.SDL_PollEvent(&e)) {
            try display.handleEvent(&e);
            if (display.state == .ending) break;
        }
    }

    debug("Main loop ended", .{});
}

/// Handle Key up events that are _not_ sent to a text input box
fn handleKeyUpEvent(
    display: *Display,
    e: *sdl.SDL_Event,
) (Allocator.Error)!void {
    const key: Key = @fromBackingInt(@intCast(e.key.key));
    const event: Event = .{ .type = .key_up, .key = key };
    trace("handle_key_up_event({any} -> {t} / {d})", .{ e.key.key, key, @backingInt(key) });

    switch (key) {
        .tab => {
            if (e.key.mod == sdl.SDL_KMOD_SHIFT or e.key.mod == sdl.SDL_KMOD_LSHIFT or e.key.mod == sdl.SDL_KMOD_RSHIFT) {
                display.selectPreviousEntity(&event);
            } else {
                display.selectNextEntity(&event);
            }
            if (display.selected != null) display.keyboard_activity = true;
            return;
        },
        .up => {
            display.selectAboveEntity(&event);
            if (display.selected != null) display.keyboard_activity = true;
            return;
        },
        .left => {
            display.selectLeftEntity(&event);
            if (display.selected != null) display.keyboard_activity = true;
            return;
        },
        .down => {
            display.selectBelowEntity(&event);
            if (display.selected != null) display.keyboard_activity = true;
            return;
        },
        .right => {
            display.selectRightEntity(&event);
            if (display.selected != null) display.keyboard_activity = true;
            return;
        },
        else => {},
    }

    if (display.selected) |selected| {
        trace("handle_key_up_event({t}) for selected {s} {s}", .{ key, @tagName(selected.type), selected.name });
        switch (selected.type) {
            .panel, .checkbox, .label, .button, .sprite => {
                if (key.isSelelectKey()) {
                    try selected.chosen(display, &.{ .type = .key_up });
                    return; // keypress handled
                }
            },
            .text_input => {
                switch (key) {
                    .backspace, .delete, .kp_backspace => {
                        try selected.keypress(display, @backingInt(Key.backspace), "", &event);
                        return; // keypress consumed by text edit box
                    },
                    .@"return", .kp_enter, .return2 => {
                        switch (selected.type) {
                            .text_input => try selected.keypress(display, @backingInt(Key.@"return"), "", &event),
                            .button => |b| try b.on_pressed.call(display, selected, &event),
                            .label => |l| try l.on_pressed.call(display, selected, &event),
                            else => {},
                        }
                        return; // keypress consumed by text edit box
                    },
                    .escape => if (display.keybindings.get(.escape)) |f| {
                        try f.call(display, &display.root, &event);
                        return; // keypress consumed by text edit box
                    },
                    else => if (!key.isMeta()) return, // keypress consumed
                }
            },
            else => {
                // Only button, label, and text_input have
                // special key handling.
            },
        }
    }

    // Unhandled keypresses fall through to user defined keybindings.
    var i = display.keybindings.iterator();
    while (i.next()) |k| {
        if (k.key_ptr.* == key) {
            trace("keypress has special handler: {t}", .{key});
            k.value_ptr.*.call(display, &display.root, &.{ .type = .key_up }) catch |f| {
                trace("keypress handler error: {t} {any}", .{ key, f });
            };
            trace("keypress special handler complete: {t}", .{key});
        }
    }
}

/// Handle key down events that are not sent to a text input box.
inline fn handleKeyDownEvent(_: *Display, _: *sdl.SDL_Event) !void {
    //
}

/// Refresh the window size information, then refresh the
/// safe area information.
pub inline fn updateScreenMetrics(display: *Display, event_code: usize) void {
    trace("updateScreenMetrics requested {s}", .{switch (event_code) {
        sdl.SDL_EVENT_DISPLAY_ORIENTATION => "SDL_EVENT_DISPLAY_ORIENTATION", //       0x151 / 337
        sdl.SDL_EVENT_WINDOW_RESIZED => "SDL_EVENT_WINDOW_RESIZED", //            0x206 / 518
        sdl.SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED => "SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED", // 0x207 / 519
        sdl.SDL_EVENT_WINDOW_SAFE_AREA_CHANGED => "SDL_EVENT_WINDOW_SAFE_AREA_CHANGED", //  0x215 / 533
        else => "",
    }});
    var updated = false;

    var width: c_int = 0;
    var height: c_int = 0;
    if (!sdl.SDL_GetWindowSizeInPixels(display.window, &width, &height)) {
        err("SDL_GetWindowSizeInPixels failed {s}", .{sdl.SDL_GetError()});
    }
    debug("SDL_GetWindowSizeInPixels width={d} height={d}", .{ width, height });

    const old_display_scale = display.display_scale;
    display.display_scale = sdl.SDL_GetWindowDisplayScale(display.window);
    if (display.display_scale == 0.0) {
        err("SDL_GetWindowDisplayScale failed {s}", .{sdl.SDL_GetError()});
    }
    display.scale = display.display_scale * display.user_scale;

    // Physical window pixel width and hight must be translated to
    // logical width and height
    const logical_width: f32 = @ceil(@as(f32, @floatFromInt(width)) / display.scale);
    const logical_height: f32 = @ceil(@as(f32, @floatFromInt(height)) / display.scale);

    if (width == 0 or height == 0) {
        warn("Window has no area/pixels/size. {d}x{d}", .{ width, height });
        updated = true;
    }

    if (display.root.rect.width != logical_width) updated = true;
    if (display.root.rect.height != logical_height) updated = true;
    if (display.root.minimum.width != logical_width) updated = true;
    if (display.root.minimum.height != logical_height) updated = true;
    if (old_display_scale != display.scale) updated = true;

    if (updated or engine.gui_debug) {
        debug("window resized {d}x{d} (scale={d}) => {d}x{d} ({d}) (scale={d}) mouse_scale={d} user_scale={d}", .{
            display.root.rect.width,
            display.root.rect.height,
            old_display_scale,
            logical_width,
            logical_height,
            display.display_scale,
            display.scale,
            display.controller_scale,
            display.user_scale,
        });
    }

    if (updated) {
        display.need_relayout = true;
        const old_controller_scale = display.controller_scale;
        const display_id = sdl.SDL_GetDisplayForWindow(display.window);
        if (display_id == 0) {
            err("SDL_GetDisplayForWindow failed {s}", .{sdl.SDL_GetError()});
        }
        display.controller_scale = sdl.SDL_GetDisplayContentScale(display_id);
        if (display.controller_scale == 0.0) {
            err("SDL_GetDisplayContentScale failed {s}", .{sdl.SDL_GetError()});
        }
        if (display.controller_scale != old_controller_scale) {
            info("Mouse/Controller scale change {d} => {d}", .{
                old_controller_scale,
                display.controller_scale,
            });
        }
    }

    display.root.rect.width = logical_width;
    display.root.rect.height = logical_height;
    display.root.minimum.width = logical_width;
    display.root.maximum.width = logical_width;
    display.root.minimum.height = logical_height;
    display.root.maximum.height = logical_height;

    display.calculateSafeArea();
}

/// Trigger `on_resized` events on each child entity in the tree.
fn propagateResizeEvent(self: *Display, entity: *Entity) bool {
    var updated = false;
    if (entity.visible == .visible)
        updated = entity.on_resized.call(self, entity);

    if (entity.type == .panel) {
        for (entity.type.panel.children.items) |child| {
            if (child.visible == .visible) {
                updated = self.propagateResizeEvent(child) or updated;
            }
        }
    }

    return updated;
}

/// Update the safe area metrics and flag if relayout is required.
fn calculateSafeArea(self: *Display) void {
    var new_safe_area: sdl.SDL_Rect = undefined;
    if (!sdl.SDL_GetWindowSafeArea(self.window, &new_safe_area)) {
        err("calculateSafeArea() unable to request safe area. (SDL_GetWindowSafeArea failed) {s}", .{sdl.SDL_GetError()});
        return;
    }
    debug("SDL_GetWindowSafeArea: {d}x{d} {d}x{d}", .{
        new_safe_area.x,
        new_safe_area.y,
        new_safe_area.w,
        new_safe_area.h,
    });

    if (self.root.rect.width <= 0 or self.root.rect.height <= 0) {
        // Android phones sometimes send negative safe areas for the
        // window size. Needs further investigation.
        warn("calculateSafeArea() aborted due to zero sized window.", .{});
        return;
    }

    if (self.physical_safe_area.x != new_safe_area.x or
        self.physical_safe_area.y != new_safe_area.y or
        self.physical_safe_area.w != new_safe_area.w or
        self.physical_safe_area.h != new_safe_area.h)
    {
        // Log when change is detected
        info("safe area changed: {d}x{d} {d}x{d}", .{
            new_safe_area.x,
            new_safe_area.y,
            new_safe_area.w,
            new_safe_area.h,
        });
        self.physical_safe_area = new_safe_area;
    }

    // SDL_GetRenderSafeArea returns physical display pixels, not
    // window pretend pixels.
    var left_pad = @as(f32, @floatFromInt(new_safe_area.x)) / self.user_scale;
    var top_pad = @as(f32, @floatFromInt(new_safe_area.y)) / self.user_scale;
    var right_pad = self.root.rect.width - left_pad - @ceil(@as(f32, @floatFromInt(new_safe_area.w)) / self.user_scale);
    var bottom_pad = self.root.rect.height - top_pad - @ceil(@as(f32, @floatFromInt(new_safe_area.h)) / self.user_scale);

    left_pad = @max(0, left_pad);
    right_pad = @max(0, right_pad);
    top_pad = @max(0, top_pad);
    bottom_pad = @max(0, bottom_pad);

    if (builtin.abi.isAndroid()) {
        left_pad = @round(left_pad / self.display_scale);
        right_pad = @round(right_pad / self.display_scale);
        top_pad = @round(top_pad / self.display_scale);
        bottom_pad = @round(bottom_pad / self.display_scale);
        if (top_pad > 0 and bottom_pad > 0) {
            if (top_pad > bottom_pad) {
                info("Android safe area hack {d},{d} -=> {d},{d}", .{
                    top_pad, bottom_pad,
                    0,       bottom_pad,
                });
                //top_pad = 0;
            } else {
                info("Android safe area hack {d},{d} -=> {d},{d}", .{
                    top_pad, bottom_pad,
                    top_pad, 0,
                });
                //bottom_pad = 0;
            }
        }
    }

    if (builtin.os.tag == .ios) {
        const id = sdl.SDL_GetDisplayForWindow(self.window);
        if (id == 0) {
            err("SDL_GetDisplayForWindow failed {s}", .{sdl.SDL_GetError()});
        }
        const orientation = sdl.SDL_GetCurrentDisplayOrientation(id);
        switch (orientation) {
            sdl.SDL_ORIENTATION_PORTRAIT => bottom_pad = 0,
            sdl.SDL_ORIENTATION_PORTRAIT_FLIPPED => top_pad = 0,
            sdl.SDL_ORIENTATION_LANDSCAPE => right_pad = 0,
            sdl.SDL_ORIENTATION_LANDSCAPE_FLIPPED => left_pad = 0,
            else => bottom_pad = 0, // SDL_ORIENTATION_UNKNOWN
        }
    }

    var updated = false;
    if (!approxEqAbs(f32, self.safe_area.left, left_pad, 0.01)) updated = true;
    if (!approxEqAbs(f32, self.safe_area.top, top_pad, 0.01)) updated = true;
    if (!approxEqAbs(f32, self.safe_area.right, right_pad, 0.01)) updated = true;
    if (!approxEqAbs(f32, self.safe_area.bottom, bottom_pad, 0.01)) updated = true;

    if (updated) {
        info("safe area updated: {d} {d} {d} {d} -=> {d} {d} {d} {d}", .{
            self.safe_area.left,  self.safe_area.top,
            self.safe_area.right, self.safe_area.bottom,
            left_pad,             top_pad,
            right_pad,            bottom_pad,
        });
        self.safe_area.left = left_pad;
        self.safe_area.right = right_pad;
        self.safe_area.top = top_pad;
        self.safe_area.bottom = bottom_pad;
        self.need_relayout = true;
    }
}

/// The mouse up event idicates a mouse click, or the end of a mouse
/// scroll/drag action.
inline fn handleMouseUpEvent(
    display: *Display,
    _: *sdl.SDL_Event,
) !void {
    var cursor: Vector = undefined;
    _ = sdl.SDL_GetMouseState(&cursor.x, &cursor.y);
    cursor = cursor.divide(display.controller_scale * display.user_scale);

    if (display.scrolling != null) {
        trace("end scrolling {s} at {any}", .{
            display.scrolling.?.name,
            cursor,
        });
        const moved = display.scroll_start.minus(cursor);
        const ignore_distance = 6;
        if (@abs(moved.x) > ignore_distance or @abs(moved.y) > ignore_distance) {
            display.scrolling.?.offset.x = @round(display.scrolling.?.offset.x);
            display.scrolling.?.offset.y = @round(display.scrolling.?.offset.y);

            // If scrolling occurred, this cant be a click
            trace("tap became scroll. proper movement on {s} at cursor={any}. offset={d}x{d}", .{
                display.scrolling.?.name,
                cursor,
                display.scrolling.?.offset.x,
                display.scrolling.?.offset.y,
            });
            switch (display.scrolling.?.type) {
                .text_area => |*t| {
                    try t.on_ui_event.call(display, display.scrolling.?, &.{ .type = .scroll_end });
                },
                .panel => |*p| {
                    try p.on_ui_event.call(display, display.scrolling.?, &.{ .type = .scroll_end });
                },
                else => {},
            }
            display.scrolling = null;
            return;
        }
        trace("tap is not scroll. minimal movement on {s} at {any}", .{
            display.scrolling.?.name,
            moved,
        });
        display.scrolling = null;
    }

    if (display.findUnderCursor(
        display.root.type.panel.children.items,
        cursor,
        .{},
        .clickable,
    )) |found| {
        found.selected(display, &.{ .type = .mouse_up });
        display.hovered = found;
        switch (found.type) {
            .panel => {
                if (found.type.panel.on_pressed.func != null) {
                    try found.type.panel.on_pressed.call(display, found, &.{ .type = .mouse_up });
                } else if (found.type.panel.scrollable.scroll.x or found.type.panel.scrollable.scroll.y) {
                    display.scrolling = found;
                    display.scroll_start = cursor;
                    trace("begin scrolling {s} at {any}", .{ found.name, cursor });
                }
            },
            .button => try found.chosen(display, &.{ .type = .mouse_up }),
            .label => try found.chosen(display, &.{ .type = .mouse_up }),
            .text_area => |*t| {
                try found.chosen(display, &.{ .type = .mouse_up });
                if (t.findTextElementUnderCursor(found, cursor)) |word| {
                    try t.on_element_event.call(display, found, &.{ .type = .mouse_up }, word);
                }
            },
            .sprite => try found.chosen(display, &.{ .type = .mouse_up }),
            .checkbox => try found.chosen(display, &.{ .type = .mouse_up }),
            .text_input => found.selected(display, &.{ .type = .mouse_up }),
            .particles, .rectangle, .progress_bar, .expander => {
                // Not clickable
            },
        }
    } else {
        trace("nothing clickable under mouse at {d:.1}x{d:.1}", .{
            cursor.x,
            cursor.y,
        });
    }
}

/// Event handler for mouse down events. This begins a scroll event,
/// or converts to a click on mouse up event later.
inline fn handleMouseDownEvent(
    display: *Display,
    _: *sdl.SDL_Event,
) !void {
    var cursor: Vector = undefined;
    _ = sdl.SDL_GetMouseState(&cursor.x, &cursor.y);
    cursor = cursor.divide(display.controller_scale * display.user_scale);

    if (display.findUnderCursor(
        display.root.type.panel.children.items,
        cursor,
        .{},
        .clickable_or_scrollable,
    )) |found| {
        switch (found.type) {
            .panel => {
                if (found.type.panel.scrollable.scroll.x or found.type.panel.scrollable.scroll.y) {
                    display.scrolling = found;
                    // scroll_start is the cursor position when drag
                    // started, used to calculate drag distance.
                    display.scroll_start = cursor;
                    // If a previos drag occured then this new drag
                    // adds to the previous drag.
                    display.scroll_initial_offset = found.offset;
                    trace("begin scrolling {s} at {any}", .{ found.name, cursor });
                }
            },
            .text_area => |*t| {
                if (found.type.text_area.scrollable.scroll.x or found.type.text_area.scrollable.scroll.y) {
                    display.scrolling = found;
                    // scroll_start is the cursor position when drag
                    // started, used to calculate drag distance.
                    display.scroll_start = cursor;
                    // If a previos drag occured then this new drag
                    // adds to the previous drag.
                    display.scroll_initial_offset = found.offset;
                    trace("begin scrolling {s} at {any}", .{ found.name, cursor });
                } else {
                    try t.on_pressed.call(display, found, &.{ .type = .mouse_down });
                    if (t.findTextElementUnderCursor(found, cursor)) |word| {
                        try t.on_element_event.call(display, found, &.{ .type = .mouse_down }, word);
                    }
                }
            },
            .label => try found.type.label.on_ui_event.call(
                display,
                found,
                &.{ .type = .mouse_down },
            ),
            .button => try found.type.button.on_ui_event.call(
                display,
                found,
                &.{ .type = .mouse_down },
            ),
            .checkbox => try found.type.checkbox.on_ui_event.call(
                display,
                found,
                &.{ .type = .mouse_down },
            ),
            else => {},
        }
    }
}

/// When the user is dragging a scrollable panel, it starts with
/// an offset `value` of zero. If the panel overflows its box,
/// then the offset value may decrease to the `min` offset or
/// increase to the `max` offset.
fn limit_scroll(min: f32, value: f32, max: f32) f32 {
    std.debug.assert(min <= max);
    if (value < min) return min;
    if (value > max) return max;
    return value;
}

/// Event handler for mouse motion
inline fn handleMouseMotionEvent(
    display: *Display,
    _: *sdl.SDL_Event,
) !void {
    var cursor: Vector = undefined;
    _ = sdl.SDL_GetMouseState(&cursor.x, &cursor.y);
    // Translate cursor position to pixel position
    cursor = cursor.divide(display.controller_scale * display.user_scale);

    if (display.scrolling) |entity| {
        // If mouse is down while movement is detected, and mouse was
        // down on a movable item, we are in scrolling/moving mode.
        const scrollable: *Entity.Scroller = switch (entity.type) {
            .text_area => |*ta| &ta.scrollable,
            .panel => |*panel| &panel.scrollable,
            else => {
                err("Cant scroll {s}. Not a panel or text area.", .{entity.name});
                return;
            },
        };

        // How far has the mouse/finger moved the item
        entity.offset = cursor.minus(display.scroll_start).add(display.scroll_initial_offset);

        // Clamp offset so we cant scroll past end at all
        // Scroll offset begins at zero, becomes a negative number
        // while scrolling/dragging left.
        const allowable_x_scroll = @min(0, entity.rect.width - scrollable.size.width);
        entity.offset.x = limit_scroll(allowable_x_scroll, entity.offset.x, 0);

        // Clamp offset so we cant scroll past start at all.
        const allowable_y_scroll = @min(0, entity.rect.height - scrollable.size.height);
        entity.offset.y = limit_scroll(allowable_y_scroll, entity.offset.y, 0);

        if (!scrollable.scroll.y) entity.offset.y = 0;
        if (!scrollable.scroll.x) entity.offset.x = 0;

        switch (display.scrolling.?.type) {
            .text_area => |*t| {
                try t.on_ui_event.call(display, display.scrolling.?, &.{ .type = .scroll_update });
            },
            .panel => |*p| {
                try p.on_ui_event.call(display, display.scrolling.?, &.{ .type = .scroll_update });
            },
            else => {},
        }

        trace("scrolling panel {s}. scrollable.size={d}x{d} panel.size={d}x{d}. draw.offset={d}x{d}", .{
            entity.name,
            scrollable.size.width,
            scrollable.size.height,
            entity.rect.width,
            entity.rect.height,
            entity.offset.x,
            entity.offset.y,
        });
        return;
    }

    const found = display.findUnderCursor(
        display.root.type.panel.children.items,
        cursor,
        .{},
        .any,
    );

    // STEP 1: Have we exited an item. Deselect this item.
    if (display.hovered) |old_item| {
        // If `found` is null, or `found` is not the `old_item` we
        // left the old item. exit ui events should be triggered.
        if (found == null or found.? != old_item) {
            trace("ended hover: {s} {s}", .{ @tagName(old_item.type), old_item.name });
            switch (old_item.type) {
                inline .button,
                .checkbox,
                .label,
                .panel,
                .rectangle,
                .sprite,
                .text_input,
                => |l| try l.on_ui_event.call(
                    display,
                    old_item,
                    &.{ .type = .mouse_exit },
                ),
                .text_area => |*t| if (t.hovered) |e| {
                    try t.on_element_event.call(display, old_item, &.{ .type = .mouse_exit }, e);
                    t.hovered = null;
                },
                .progress_bar, .particles, .expander => {},
            }
            old_item.hovered = false;
            display.hovered = null;
        } else {
            // `found` item is set, and we were already hovering over it.
            // no exit ui events needs to be triggered.
        }
    }

    if (found) |f| {
        // STEP 2: We found an item, and it is not the currently hovered item.
        // Mark the newly hovered item and trigger mouse entered events
        if (found != display.hovered) {
            trace("entered hover({s} {s}) pos: {d}x{d} size: {d}x{d}  min: {d}x{d}   max: {d}x{d}", .{
                @tagName(found.?.type),
                found.?.name,
                found.?.rect.x,
                found.?.rect.y,
                found.?.rect.width,
                found.?.rect.height,
                found.?.minimum.width,
                found.?.minimum.height,
                found.?.maximum.width,
                found.?.maximum.height,
            });
            switch (f.type) {
                inline .button,
                .checkbox,
                .label,
                .rectangle,
                .sprite,
                .text_input,
                => |l| try l.on_ui_event.call(display, f, &.{ .type = .mouse_enter }),
                .panel => |p| if (engine.gui_debug) {
                    trace("on_mouse_enter({s} {s}) scrollable.size={d}x{d} rect={d}x{d}", .{
                        @tagName(f.type),
                        f.name,
                        p.scrollable.size.width,
                        p.scrollable.size.height,
                        f.rect.width,
                        f.rect.height,
                    });
                    try p.on_ui_event.call(display, f, &.{ .type = .mouse_enter });
                },
                .text_area => |*t| {
                    try t.on_ui_event.call(display, f, &.{ .type = .mouse_enter });
                    t.hovered = null;
                },
                .progress_bar, .particles, .expander => {},
            }
            display.hovered = found.?;
            display.hovered.?.hovered = true;
        } else {
            if (engine.gui_debug) {
                //debug("mouse over: {s} {s}", .{ @tagName(found.?.type), found.?.name });
            }
        }

        // STEP3: No matter if we just entered a text_area, or we moved
        // inside the text area, there are `on_element_event`s that must
        // be triggered.
        if (f.type == .text_area) {
            //trace("motion over {t} {s} {d}x{d} {d}x{d}", .{ f.type, f.name, f.rect.x, f.rect.y, f.rect.width, f.rect.height });
            if (f.type.text_area.findTextElementUnderCursor(f, cursor)) |e| {
                if (f.type.text_area.hovered == null or f.type.text_area.hovered != e) {
                    f.type.text_area.hovered = e;
                    try f.type.text_area.on_element_event.call(display, f, &.{ .type = .mouse_enter }, e);
                }
            } else {
                if (f.type.text_area.hovered) |hovered| {
                    try f.type.text_area.on_element_event.call(display, f, &.{ .type = .mouse_exit }, hovered);
                    f.type.text_area.hovered = null;
                }
            }
        }
    }
}

/// Register an event type that can used with `triggerEventHook` to trigger
/// a callback on the main thread. Use `setEventHook` on app startup to enable this.
pub fn registerEventHook(_: *Display) u32 {
    // Request 1 event uid and return it.
    return sdl.SDL_RegisterEvents(1);
}

/// Send an event message to be handled on the main thread by the
/// `event_hook` callback handler. Use `setEventHook` on app startup to enable this.
pub fn triggerEventHook(_: *Display, id: u32) bool {
    var event: sdl.SDL_Event = undefined;
    event.type = id;
    const result = sdl.SDL_PushEvent(&event);
    if (!result) debug("send event hook callback {d} failed.", .{id});
    return result;
}

/// Specify the callback function to be called from the main thread when a
/// `triggerEventHook` is called from a background/non-main thread.
pub fn setEventHook(self: *Display, ptr: *anyopaque, func: *const fn (ptr: *anyopaque, Allocator, u32) Allocator.Error!void) void {
    self.event_hook = .{
        .ptr = ptr,
        .func = func,
    };
}

/// Specify the callback function to be called from the main thread when a
pub fn setThemeChangeHook(self: *Display, ptr: *anyopaque, func: *const fn (ptr: *anyopaque, *Display) Allocator.Error!void) void {
    self.theme_change = .{
        .ptr = ptr,
        .func = func,
    };
}

pub fn setOnStartup(self: *Display, ptr: *anyopaque, func: *const fn (ptr: *anyopaque, *Display) Allocator.Error!void) void {
    self.startup_hook = .{
        .ptr = ptr,
        .func = func,
    };
}

pub fn setOnShutdown(self: *Display, ptr: *anyopaque, func: *const fn (ptr: *anyopaque, *Display) Allocator.Error!void) void {
    self.shutdown_hook = .{
        .ptr = ptr,
        .func = func,
    };
}

/// Handle an event on the event queue.
pub fn handleEvent(
    self: *Display,
    e: *sdl.SDL_Event,
) (Allocator.Error)!void {
    switch (e.type) {
        sdl.SDL_EVENT_TEXT_INPUT => {
            if (self.selected) |selected| {
                if (selected.type == .text_input) {
                    try selected.keypress(
                        self,
                        nextUnicodeChar(e.text.text),
                        nextUnicodeSlice(e.text.text),
                        &.{ .type = .key_up },
                    );
                } else {
                    err("text input event on non text_input entity.", .{});
                }
            } else {
                err("text input event when nothing selected.", .{});
            }
        },
        sdl.SDL_EVENT_KEY_UP => try self.handleKeyUpEvent(e),
        sdl.SDL_EVENT_KEY_DOWN => try self.handleKeyDownEvent(e),
        sdl.SDL_EVENT_MOUSE_BUTTON_DOWN => try self.handleMouseDownEvent(e),
        sdl.SDL_EVENT_MOUSE_BUTTON_UP => try self.handleMouseUpEvent(e),
        sdl.SDL_EVENT_MOUSE_MOTION => try self.handleMouseMotionEvent(e),

        sdl.SDL_EVENT_SYSTEM_THEME_CHANGED => self.updateSystemTheme(),
        sdl.SDL_EVENT_DISPLAY_ORIENTATION, //       0x151 / 337
        sdl.SDL_EVENT_WINDOW_RESIZED, //            0x206 / 518
        sdl.SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED, // 0x207 / 519
        sdl.SDL_EVENT_WINDOW_SAFE_AREA_CHANGED, //  0x215 / 533
        => self.updateScreenMetrics(e.type),

        sdl.SDL_EVENT_QUIT => self.endMainLoop(),

        sdl.SDL_EVENT_TERMINATING => {},
        sdl.SDL_EVENT_LOW_MEMORY => {},
        sdl.SDL_EVENT_WILL_ENTER_BACKGROUND => {},
        sdl.SDL_EVENT_DID_ENTER_BACKGROUND => {
            if (self.state == .running) {
                info("Entered background mode. Paused", .{});
                self.state = .paused;
            }
        },
        sdl.SDL_EVENT_WILL_ENTER_FOREGROUND => {},
        sdl.SDL_EVENT_DID_ENTER_FOREGROUND => {
            if (self.state == .paused) {
                info("Exited background mode. Running", .{});
                self.state = .running;
            }
        },

        else => {
            // Unhandled events can be caught by an event hook.
            trace("Unhandled SDL event {d}", .{e.type});
            _ = try self.event_hook.call(self.allocator, e.type);
        },
    }
}

/// Set the user preferred screen scale.
pub fn setUserScale(display: *Display, scale: Scale) void {
    if (scale == .unknown)
        display.user_scale = 1
    else
        display.user_scale = scale.float();
    display.scale = display.display_scale * display.user_scale;
    display.updateScreenMetrics(0);
    display.need_relayout = true;
}

/// Lookoup the user preferred screen scale.
pub fn user_scale_setting(display: *Display) Scale {
    return Scale.from_float(display.user_scale);
}

pub inline fn renderTexture(
    self: *Display,
    texture: *sdl.SDL_Texture,
    source: ?*const Rect,
    dest: *const Rect,
) void {
    const rect: sdl.SDL_FRect = .{
        .x = dest.x * self.scale,
        .y = dest.y * self.scale,
        .w = dest.width * self.scale,
        .h = dest.height * self.scale,
    };
    //_ = sdl.SDL_SetTextureScaleMode(texture, sdl.SDL_SCALEMODE_PIXELART);
    _ = sdl.SDL_RenderTexture(
        self.renderer,
        texture,
        if (source) |from| @ptrCast(from) else null,
        &rect,
    );
}

pub inline fn renderTextureWithMod(
    self: *Display,
    texture: *sdl.SDL_Texture,
    mod: *const engine.Colour,
    source: ?*const Rect,
    dest: *const Rect,
) void {
    const rect: sdl.SDL_FRect = .{
        .x = dest.x * self.scale,
        .y = dest.y * self.scale,
        .w = dest.width * self.scale,
        .h = dest.height * self.scale,
    };
    _ = sdl.SDL_SetTextureAlphaMod(texture, mod.a);
    _ = sdl.SDL_SetTextureColorMod(texture, mod.r, mod.g, mod.b);
    //_ = sdl.SDL_SetTextureScaleMode(texture, sdl.SDL_SCALEMODE_PIXELART);
    _ = sdl.SDL_RenderTexture(
        self.renderer,
        texture,
        if (source) |from| @ptrCast(from) else null,
        &rect,
    );
}

/// Draw an outline of a rectangle. Used in debug mode to highlight where
/// items appear on the screen.
pub fn renderRectangle(
    self: *Display,
    border_width: f32,
    colour: Colour,
    rect: Rect,
) void {
    if (border_width > 0 and colour.a > 0) {
        _ = sdl.SDL_SetRenderDrawColor(self.renderer, 255, 255, 255, 255);
        var dest: Rect = .{
            .x = rect.x * self.scale,
            .y = rect.y * self.scale,
            .width = rect.width * self.scale,
            .height = border_width * self.scale,
        };
        _ = sdl.SDL_SetRenderDrawColor(
            self.renderer,
            colour.r,
            colour.g,
            colour.b,
            colour.a,
        );
        _ = sdl.SDL_RenderFillRect(self.renderer, @ptrCast(&dest));
        dest.y = (rect.y + rect.height - border_width) * self.scale;
        _ = sdl.SDL_RenderFillRect(self.renderer, @ptrCast(&dest));
        var dest2: Rect = .{
            .x = rect.x * self.scale,
            .y = rect.y * self.scale,
            .width = border_width * self.scale,
            .height = rect.height * self.scale,
        };
        _ = sdl.SDL_RenderFillRect(self.renderer, @ptrCast(&dest2));
        dest2.x = (rect.x + rect.width - border_width) * self.scale;
        _ = sdl.SDL_RenderFillRect(self.renderer, @ptrCast(&dest2));
    }
}

/// Draw a solid filled rectangle.
pub fn renderSolidRectangle(
    self: *Display,
    colour: Colour,
    rect: *const Rect,
) void {
    const dest: sdl.SDL_FRect = .{
        .x = rect.x * self.scale,
        .y = rect.y * self.scale,
        .w = rect.width * self.scale,
        .h = rect.height * self.scale,
    };
    _ = sdl.SDL_SetRenderDrawColor(self.renderer, colour.r, colour.g, colour.b, colour.a);
    _ = sdl.SDL_RenderFillRect(self.renderer, &dest);
}

/// Draw a simple line.
pub fn renderLine(
    self: *Display,
    border_width: f32,
    colour: Colour,
    start: Vector,
    end: Vector,
) void {
    if (border_width > 0 and colour.a > 0) {
        _ = sdl.SDL_SetRenderDrawColor(self.renderer, 255, 255, 255, 255);
        var dest: Rect = .{
            .x = (if (start.x < end.x) start.x else end.x) * self.scale,
            .y = (if (start.y < end.y) start.y else end.y) * self.scale,
            .width = @abs(end.x - start.x) * self.scale,
            .height = @abs(end.y - start.y) * self.scale,
        };
        if (dest.width == 0) dest.width = border_width;
        if (dest.height == 0) dest.height = border_width;
        // Try to centre the line
        dest.x -= border_width / 2;
        dest.y -= border_width / 2;
        _ = sdl.SDL_SetRenderDrawColor(
            self.renderer,
            colour.r,
            colour.g,
            colour.b,
            colour.a,
        );
        _ = sdl.SDL_RenderFillRect(self.renderer, @ptrCast(&dest));
    }
}

pub inline fn render9GridTexture(
    self: *Display,
    texture: *sdl.SDL_Texture,
    image_corner_radius: f32,
    dest: *const Rect,
    corner_radius: f32,
) void {
    const rect: sdl.SDL_FRect = .{
        .x = dest.x * self.scale,
        .y = dest.y * self.scale,
        .w = dest.width * self.scale,
        .h = dest.height * self.scale,
    };

    const corner = if (corner_radius * 2 > @abs(dest.height))
        @abs(dest.height) / 2
    else
        corner_radius;

    //_ = sdl.SDL_SetTextureScaleMode(texture, sdl.SDL_SCALEMODE_PIXELART);
    _ = sdl.SDL_RenderTexture9Grid(
        self.renderer,
        texture,
        null,
        image_corner_radius,
        image_corner_radius,
        image_corner_radius,
        image_corner_radius,
        corner / image_corner_radius,
        &rect,
    );
}

/// Handle request to increase UI size.
pub fn increaseSize(
    self: *Display,
    display: *Display,
    _: *Entity,
    _: *const Event,
) void {
    display.user_scale = if (display.user_scale == 0.5)
        0.75
    else if (display.user_scale == 0.75)
        1
    else if (display.user_scale == 1.0)
        1.25
    else if (display.user_scale == 1.25)
        if (engine.gui_debug and builtin.mode == .debug) 1.5 else 1.25
    else if (engine.gui_debug and builtin.mode == .debug) 1.5 else 1.25;

    self.updateScreenMetrics(0);
    debug("Increase size. {d}*{d} = {d}", .{
        display.display_scale,
        display.user_scale,
        display.scale,
    });
}

/// Handle request to decrease UI size.
pub fn decreaseSize(
    self: *Display,
    display: *Display,
    _: *Entity,
    _: *const Event,
) void {
    debug("size = {d}", .{display.user_scale});
    display.user_scale = if (display.user_scale == 0.75)
        if (engine.gui_debug and builtin.mode == .debug) 0.5 else 0.75
    else if (display.user_scale == 1.0)
        0.75
    else if (display.user_scale == 1.25)
        1.0
    else if (display.user_scale == 1.5)
        1.25
    else if (engine.gui_debug and builtin.mode == .debug) 0.5 else 0.75;
    self.updateScreenMetrics(0);
    debug("Decrease size. {d}*{d} = {d}", .{
        display.display_scale,
        display.user_scale,
        display.scale,
    });
}

pub fn dumpEntityTree(
    parent: *Entity,
    gpa: Allocator,
    depth: usize,
) Allocator.Error!void {
    var out = std.ArrayList(u8).empty;
    defer out.deinit(gpa);
    const pad = "                                                          ";
    try out.print(gpa, "{s}{s} {f}", .{
        pad[0..depth],
        pad[0..depth],
        parent,
    });
    debug("{s}", .{out.items});
    if (parent.type == .panel) {
        for (parent.type.panel.children.items) |child| {
            if (child.visible == .visible)
                try dumpEntityTree(child, gpa, depth + 1);
        }
    }
}

/// Log the basic metrics for each used and cached character.
pub fn dumpFonts(
    self: *Display,
    _: *Display,
    _: *Entity,
    _: *const Event,
) Allocator.Error!void {
    if (!engine.gui_debug and builtin.mode != .debug) return;

    for (self.fonts.items) |font| {
        var i = font.cache.iterator();
        while (i.next()) |entry| {
            const value = entry.value_ptr;
            info("font={s} glyph={d} char={u} bitmap={d}x{d} ({d}x{d}) lsb={d} advance={d} offset={d}/{d} scale={d}/{d}", .{
                font.name,
                entry.key_ptr.*,
                value.codepoint,
                value.width,
                value.height,
                if (value.height > 0) value.texture.w else 0,
                if (value.height > 0) value.texture.h else 0,
                value.left_side_bearing,
                value.advance,
                value.x_offset,
                value.y_offset,
                value.x_scale,
                value.y_scale,
            });
        }
    }
}

/// Dump all currently visible on screen entities to the log.
pub fn dumpEntities(
    self: *Display,
    _: *Display,
    _: *Entity,
    _: *const Event,
) Allocator.Error!void {
    if (!engine.gui_debug and builtin.mode != .debug) return;
    try dumpEntityTree(&self.root, self.allocator, 0);
}

/// Keypress event handler expects `display`, `entity` and `allocator`.
fn makeBundle(
    display: *Display,
    _: *Display,
    _: *Entity,
    _: *const Event,
) error{OutOfMemory}!void {
    if (display.config.app_bundle_output == null or display.config.app_bundle_output.?.len == 0) {
        info("config.app_bundle_output not specified. Not making bundle.", .{});
        return;
    }

    if (display.required_resource.count() == 0) {
        info("no resources in manifest, nothing to bundle.", .{});
        return;
    }

    //const base_folder = find_base_folder(allocator, RESOURCE_BUNDLE_FILENAME) catch |e| {
    //    err("make_bundle failed to find app folder. {any}", .{e});
    //    return;
    //};
    //defer if (base_folder.len > 0) {
    //    allocator.free(base_folder);
    //};

    info("making resource bundle: {s}", .{display.config.app_bundle_output.?});

    display.resources.saveBundle(
        display.allocator,
        display.io,
        std.Io.Dir.cwd(),
        display.config.app_bundle_output.?,
        display.required_resource,
        &.{},
        std.Io.Dir.cwd(),
        "/tmp",
    ) catch |e| {
        info("save resource bundle failed. {s} {any}", .{ display.config.app_bundle_output.?, e });
    };
}

/// Add an empty panel that keeps a space open in a list of entities.
pub fn add_spacer(
    display: *Display,
    parent: *Entity,
    size: f32,
) (Error || Allocator.Error || Resources.Error)!*Entity {
    return try parent.add(.{
        .name = "spacer",
        .rect = .{ .width = size, .height = size },
        .layout = .{ .x = .shrinks, .y = .shrinks },
        .minimum = .{ .width = size, .height = size },
        .type = .{ .panel = .{} },
    }, display);
}

/// Add a label with generic settings needed for a paragraph.
pub fn add_paragraph(
    display: *Display,
    parent: *Entity,
    size: TextSize,
    name: []const u8,
    text: []const u8,
) (Error || Allocator.Error || Resources.Error)!void {
    _ = name;
    _ = try parent.add(.{
        .layout = .{ .y = .shrinks, .x = .grows },
        .type = .{ .label = .{
            .text = text,
            .text_size = size,
        } },
    }, display);
}

/// Keypress `Callback` handler to toggle development mode related flags.
pub fn toggleDevMode(
    _: *Display,
    _: *Display,
    _: *Entity,
    _: *const Event,
) Allocator.Error!void {
    log.log_level = switch (log.log_level) {
        .trace => .debug,
        .debug => .info,
        .info => if (builtin.mode == .debug) .trace else .debug,
        else => if (builtin.mode == .debug) .trace else .debug,
    };

    engine.gui_debug = if (builtin.mode == .debug)
        log.log_level == .trace
    else
        log.log_level == .debug;

    info("Dev mode: gui_debug={any} log_level={t}", .{
        engine.gui_debug,
        log.log_level,
    });
}

pub const Callback = struct {
    func: ?*const fn (ptr: *anyopaque, *Display) Allocator.Error!void = null,
    ptr: *anyopaque = undefined,

    pub const empty: @This() = .{ .func = null };

    pub fn call(
        self: Callback,
        display: *Display,
    ) Allocator.Error!void {
        if (self.func) |f| return f(self.ptr, display);
    }
};

/// When an audio file finishes playing, a `handler` object handles
/// any playback completion notification that might be needed.
fn completedAudioPlayback(audio: ?*anyopaque, _: ?*mixer.MIX_Track) callconv(.c) void {
    debug("audio completed.", .{});
    const progress: ?*Audio.Progress = @ptrCast(@alignCast(audio));
    if (progress == null) {
        err("playback complete handler called with null callback handler.", .{});
        return;
    }
    const handler = progress orelse return;

    debug("playback complete {s} refs {d} (will become refs={d}) retained={t}", .{
        handler.audio.name,
        handler.audio.references,
        handler.audio.references - 1,
        handler.audio.retained,
    });

    if (handler.audio.references > 0)
        handler.audio.references -= 1
    else
        err("completedAudioPlayback on audio with no references?", .{});

    if (handler.callback) |callback| {
        callback.call(handler.gpa, handler.audio) catch |e| {
            err("completedAudioPlayback callback handler failed. {any}", .{e});
        };
    }

    if (handler.audio.references == 0 and handler.audio.retained == .autorelease) {
        if (handler.audio.previous == null) {
            handler.audio_cache.* = handler.audio.next;
            handler.audio_cache.*.?.previous = null;
        } else {
            handler.audio.previous.?.next = handler.audio.next;
            if (handler.audio.next != null) {
                handler.audio.next.?.previous = handler.audio.previous;
            }
        }
        debug("releasing {s} refs={d} ({t})", .{
            handler.audio.name,
            handler.audio.references,
            handler.audio.retained,
        });
        handler.audio.destroy(handler.gpa);
    } else {
        debug("keeping {s} refs={d} ({t})", .{
            handler.audio.name,
            handler.audio.references,
            handler.audio.retained,
        });
    }

    handler.gpa.destroy(handler);
}

pub const U32Callback = struct {
    func: ?*const fn (ptr: *anyopaque, allocator: Allocator, e: u32) Allocator.Error!void = null,
    ptr: *anyopaque = undefined,

    pub const empty: @This() = .{ .func = null };

    pub fn call(
        self: @This(),
        allocator: Allocator,
        value: u32,
    ) Allocator.Error!void {
        if (self.func) |f| return f(self.ptr, allocator, value);
    }
};

/// Holds the raw image data after it is decoded from a resource bundle.
const SurfaceInfo = struct {
    buffer: []const u8,
    img: zstbi.Image,
    surface: *sdl.SDL_Surface,

    pub fn deinit(si: *@This(), gpa: Allocator) void {
        gpa.free(si.buffer);
        si.img.deinit();
        sdl.SDL_DestroySurface(si.surface);
    }
};

/// Read the first unicode character from a c string, in the form of a slice.
inline fn nextUnicodeSlice(text: [*c]const u8) []const u8 {
    const l = std.unicode.utf8ByteSequenceLength(text[0]) catch return "";
    return text[0..l];
}

/// Read the first unicode character from a zero terminated
/// c string, in the form of an integer.
inline fn nextUnicodeChar(text: [*c]const u8) u21 {
    const l = std.unicode.utf8ByteSequenceLength(text[0]) catch return text[0];
    return switch (l) {
        1 => text[0],
        2 => std.unicode.utf8Decode2(text[0..2].*),
        3 => std.unicode.utf8Decode3(text[0..3].*),
        4 => std.unicode.utf8Decode4(text[0..4].*),
        else => text[0],
    } catch text[0];
}

/// Capture _all_ zig log messages for the engine log system.
pub const std_options: std.Options = .{
    .log_level = .debug,
    .logFn = @import("log.zig").log_capture,
};

const audio_config: mixer.SDL_AudioSpec = .{
    .freq = 44100,
    .format = mixer.SDL_AUDIO_S16LE,
    .channels = 2,
};

pub inline fn clamp(min: f32, value: f32, max: f32) f32 {
    if (value < min) return min;
    if (max <= 0) return value;
    if (value > max) return max;
    return value;
}

pub fn directional_clamp(mode: LayoutSize, min: f32, value: f32, max: f32) f32 {
    if (mode == .grows)
        if (max > 0) return max;
    if (mode == .shrinks)
        if (min > 0) return min;
    return clamp(min, value, max);
}

/// On some android devices, the safe area information is not instantly
/// available on startup. Check the safe area every ~500ms and give up
/// after a few seconds.
pub export fn androidSafeAreaHack(
    record: ?*anyopaque,
    timer_id: u32,
    interval: u32,
) callconv(.c) u32 {
    info("android safe area hack interval={d}", .{interval});
    _ = timer_id;

    const display: ?*Display = @ptrCast(@alignCast(record));
    display.?.updateScreenMetrics(0);

    const got_safe_area = display.?.safe_area.top != 0 or
        display.?.safe_area.bottom != 0 or
        display.?.safe_area.left != 0 or
        display.?.safe_area.right != 0;

    if (got_safe_area) {
        info("androd hack applied. discovered safe area", .{});
        return 0;
    }

    // Repeat the timer after a few seconds. Use the `interval` to count.
    return if (interval == 470) 0 else interval - 1;
}

test "clamp" {
    try eq(10, clamp(10, 0, 30));
    try eq(20, clamp(10, 20, 30));
    try eq(30, clamp(10, 40, 30));

    try eq(10, clamp(10, 0, 0));
    try eq(20, clamp(10, 20, 0));
    try eq(40, clamp(10, 40, 0));

    try eq(10, clamp(10, 0, -10));
    try eq(20, clamp(10, 20, -10));
    try eq(40, clamp(10, 40, -10));
}

test "directional_clamp" {
    try eq(10, directional_clamp(.fixed, 10, 0, 30));
    try eq(20, directional_clamp(.fixed, 10, 20, 30));
    try eq(30, directional_clamp(.fixed, 10, 40, 30));

    try eq(10, directional_clamp(.fixed, 10, 0, 0));
    try eq(20, directional_clamp(.fixed, 10, 20, 0));
    try eq(40, directional_clamp(.fixed, 10, 40, 0));

    try eq(10, directional_clamp(.fixed, 10, 0, -10));
    try eq(20, directional_clamp(.fixed, 10, 20, -10));
    try eq(40, directional_clamp(.fixed, 10, 40, -10));

    try eq(10, directional_clamp(.shrinks, 10, 0, 30));
    try eq(10, directional_clamp(.shrinks, 10, 20, 30));
    try eq(10, directional_clamp(.shrinks, 10, 40, 30));

    try eq(10, directional_clamp(.shrinks, 10, 0, 0));
    try eq(10, directional_clamp(.shrinks, 10, 20, 0));
    try eq(10, directional_clamp(.shrinks, 10, 40, 0));

    try eq(10, directional_clamp(.shrinks, 10, 0, -10));
    try eq(10, directional_clamp(.shrinks, 10, 20, -10));
    try eq(10, directional_clamp(.shrinks, 10, 40, -10));

    try eq(30, directional_clamp(.grows, 10, 0, 30));
    try eq(30, directional_clamp(.grows, 10, 20, 30));
    try eq(30, directional_clamp(.grows, 10, 40, 30));

    try eq(10, directional_clamp(.grows, 10, 0, 0));
    try eq(20, directional_clamp(.grows, 10, 20, 0));
    try eq(40, directional_clamp(.grows, 10, 40, 0));

    try eq(10, directional_clamp(.grows, 10, 0, -10));
    try eq(20, directional_clamp(.grows, 10, 20, -10));
    try eq(40, directional_clamp(.grows, 10, 40, -10));
}

const eq = std.testing.expectEqual;

test "init catch" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    // The display takes ownership of the resources object
    var display = try Display.create(allocator, io, try getTestConfig(io));
    defer display.destroy();
}

fn create_label(
    allocator: Allocator,
    display: *Display,
    settings: Entity,
) (Error || Allocator.Error || Resources.Error)!*Entity {
    const entity = try display.allocator.create(Entity);
    entity.* = settings;
    try display.setup_entity(allocator, entity);
    return entity;
}

test "text input sizing" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var display = try headless_display(allocator, io, 1000, 1600, 2);
    defer display.destroy();

    var panel = try display.addPanel(.{
        .type = .{ .panel = .{ .direction = .vertical } },
        .layout = .{ .x = .grows, .y = .grows },
    });

    // Add test font so we can test label layout
    try std.testing.expect(display.resources.by_uid.count() > 0);
    try display.setDefaultFont("Roboto-Light", .unknown, .{});

    {
        // Create a fixed sized label with enough space
        const l = try panel.add(.{
            .name = "hello",
            .rect = .{ .width = 500, .height = 60 },
            .minimum = .{ .width = 300, .height = 50 },
            .maximum = .{ .width = 401, .height = 201 },
            .type = .{ .label = .{ .text = "Hello world" } },
            .layout = .{ .x = .fixed, .y = .grows },
        }, display);
        l.pad = .{ .top = 0, .bottom = 0, .left = 0, .right = 0 };
        try eq(401, l.minimumNeededWidth(500));
        try eq(50, l.minimumNeededHeight(500));
        panel.removeEntities(display);
    }

    {
        // Create a fixed sized label with minimum
        const l = try panel.add(.{
            .name = "hello",
            .rect = .{ .width = 500, .height = 60 },
            .minimum = .{ .width = 300, .height = 55 },
            .maximum = .{ .width = 401, .height = 201 },
            .type = .{ .label = .{ .text = "Hello world" } },
            .layout = .{ .x = .fixed, .y = .fixed },
        }, display);
        l.pad = .{ .top = 0, .bottom = 0, .left = 0, .right = 0 };
        try eq(401, l.minimumNeededWidth(500));
        try eq(60, l.minimumNeededHeight(500));
        panel.removeEntities(display);
    }

    {
        // The parent desires to shrink, but the child label desires to grow.
        // So a label (and its parent) should shrink down to the minimum if
        // possible. The child label should not grow because the parent governs
        // it.
        panel.layout.x = .shrinks;
        display.need_relayout = true;
        display.relayout();
        const l = try panel.add(.{
            .name = "hello",
            .rect = .{ .width = 200, .height = 100 },
            .minimum = .{ .width = 300, .height = 20 },
            .maximum = .{ .width = 401, .height = 201 },
            .type = .{ .label = .{ .text = "Hello world" } },
            .layout = .{ .x = .grows, .y = .shrinks },
        }, display);
        l.pad = .{ .top = 0, .bottom = 0, .left = 0, .right = 0 };
        display.need_relayout = true;
        display.relayout();
        try std.testing.expectApproxEqAbs(96, l.type.label.elements.last().?.location.x + l.type.label.elements.last().?.location.width, 0.1);
        try eq(300, panel.rect.width);
        try eq(300, Label.layout(l, 100).minimum_width);
        try eq(350, Label.layout(l, 350).minimum_width);
        try eq(401, Label.layout(l, 450).minimum_width);
        try eq(401, l.minimumNeededWidth(500));
        display.need_relayout = true;
        display.relayout();
        try eq(300, panel.rect.width);
        try eq(300, l.rect.width);
        try eq(TextSize.normal.size(), l.minimumNeededHeight(500));
        panel.removeEntities(display);
        panel.layout.x = .grows;
        display.need_relayout = true;
        display.relayout();
    }

    {
        // The parent desires to grow and so does the label so they both
        // hit their maximum.
        panel.layout.x = .grows;
        display.need_relayout = true;
        display.relayout();
        const l = try panel.add(.{
            .name = "hello",
            .rect = .{ .width = 200, .height = 100 },
            .minimum = .{ .width = 300, .height = 20 },
            .maximum = .{ .width = 401, .height = 201 },
            .type = .{ .label = .{ .text = "Hello world" } },
            .layout = .{ .x = .grows, .y = .shrinks },
        }, display);
        l.pad = .{ .top = 0, .bottom = 0, .left = 0, .right = 0 };
        display.need_relayout = true;
        display.relayout();
        try std.testing.expectApproxEqAbs(96, l.type.label.elements.last().?.location.x + l.type.label.elements.last().?.location.width, 0.1);
        try eq(1000, panel.rect.width);
        try eq(300, Label.layout(l, 100).minimum_width);
        try eq(350, Label.layout(l, 350).minimum_width);
        try eq(401, Label.layout(l, 450).minimum_width);
        try eq(401, l.minimumNeededWidth(500));
        try eq(TextSize.normal.size(), l.minimumNeededHeight(500));
        panel.removeEntities(display);
        panel.layout.x = .grows;
        display.need_relayout = true;
        display.relayout();
    }

    {
        // Create a label with full shrinking
        const l = try panel.add(.{
            .name = "hello",
            .rect = .{ .width = 1, .height = 1 },
            .minimum = .{ .width = 1, .height = 20 },
            .maximum = .{ .width = 401, .height = 201 },
            .type = .{ .label = .{ .text = "Hello world" } },
            .layout = .{ .x = .shrinks, .y = .shrinks },
            .pad = .{ .top = 0, .bottom = 0, .left = 0, .right = 0 },
        }, display);
        l.pad = .{ .top = 0, .bottom = 0, .left = 0, .right = 0 };
        display.need_relayout = true;
        display.relayout();
        try eq(2, l.type.label.elements.items.len);
        // Bitmap/Pixel width of first word in this font is 197 pixels
        try eq(45, @ceil(l.type.label.elements.items[0].width));
        // Bitmap/Pixel width of second word in this font is 197 pixels
        try eq(48, @ceil(l.type.label.elements.items[1].width));

        try eq(0, @round(l.type.label.elements.items[0].location.x));
        try eq(0, @round(l.type.label.elements.items[0].location.y));

        try eq(49, @round(l.type.label.elements.items[1].location.x));
        try eq(0, @round(l.type.label.elements.items[1].location.y));

        // Display width of the words when rendered to the physical display
        try std.testing.expectApproxEqAbs(96, l.rect.width, 0.1);
        try eq(96, @round(l.minimumNeededWidth(500)));

        // TODO: Is this correct? Why is it * 2 ?
        try eq(
            2 * TextSize.normal.size(),
            l.minimumNeededHeight(500),
        );
        // Display width on physical display with word wrap
        try eq(
            2 * TextSize.normal.size(),
            l.minimumNeededHeight(40 * display.display_scale),
        );
        panel.removeEntities(display);
    }

    panel = try display.addPanel(.{
        .rect = .{ .width = 500, .height = 200 },
        .minimum = .{ .width = 5, .height = 8 },
        .type = .{ .panel = .{ .spacing = 0, .direction = .vertical } },
        .layout = .{ .x = .shrinks, .y = .shrinks },
    });
    try eq(5, panel.minimumNeededWidth(500));
    try eq(8, panel.minimumNeededHeight(500));

    // Fixed width and height cant be shrunk or grown, except if minimum
    // or maximum override it.
    var label = try panel.add(.{
        .name = "hello",
        .rect = .{ .width = 500, .height = 60 },
        .minimum = .{ .width = 300, .height = 10 },
        .maximum = .{ .width = 600, .height = 200 },
        .type = .{ .label = .{ .text = "Hello world" } },
        .layout = .{ .x = .fixed, .y = .fixed },
    }, display);
    label.pad = .{ .top = 0, .bottom = 0, .left = 0, .right = 0 };
    try eq(500, label.minimumNeededWidth(500));
    try eq(60, label.minimumNeededHeight(500));

    // Another label.
    // Fixed width and height cant be shrunk or grown, except if minimum
    // or maximum override it.
    label = try panel.add(.{
        .name = "hello",
        .rect = .{ .width = 295, .height = 60 },
        .minimum = .{ .width = 300, .height = 100 },
        .maximum = .{ .width = 401, .height = 201 },
        .type = .{ .label = .{ .text = "Hello world" } },
        .layout = .{ .x = .fixed, .y = .fixed },
    }, display);
    label.pad = .{ .top = 0, .bottom = 0, .left = 0, .right = 0 };
    try eq(300, label.minimumNeededWidth(500));
    try eq(100, label.minimumNeededHeight(500));

    try eq(22, TextSize.normal.size());
    try eq(33, TextSize.heading.size());
    label.minimum.height = TextSize.normal.size();
    try eq(22, label.minimum.height);
    label.minimum.width = TextSize.normal.size();
    label.layout.x = .shrinks;
    label.layout.y = .shrinks;

    // Min width at normal size
    display.need_relayout = true;
    display.relayout();
    try eq(96, label.minimumNeededWidth(500));

    // min width at heading size
    label.type.label.text_size = .heading;
    display.need_relayout = true;
    display.relayout();
    try eq(96, @round(label.minimumNeededWidth(500)));

    // Parent wants to shrink but child wants to grow.
    panel.layout.x = .shrinks;
    panel.layout.y = .shrinks;
    label.layout.x = .grows;
    label.layout.y = .shrinks;

    label.pad.top = 0;
    label.pad.bottom = 0;
    display.need_relayout = true;
    display.relayout();
    debug("label size={d}x{d} min={d}x{d}  max={d}x{d} ", .{
        label.rect.width,
        label.rect.height,
        label.minimum.width,
        label.minimum.height,
        label.maximum.width,
        label.maximum.height,
    });

    // The label grows and has a maximum of 401.
    // The parent wants to shrink but can accommodate 401.
    try eq(401, @round(label.rect.width)); // Label has 401 as maximum
    try eq(500, @trunc(panel.rect.width));
    // The height is two lines (44*2)
    try eq(33, @trunc(label.rect.height)); // label min height = 22, text size = `heading`=*1.5 at double screen density
    try eq(33 + 60, @trunc(panel.rect.height)); // Panel has two labes
}

test "test_init" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var display: *Display = try .create(allocator, io, try getTestConfig(io));
    defer display.destroy();

    var panel = try display.addPanel(.{
        .rect = .{ .width = 500, .height = 200 },
        .minimum = .{ .width = 5, .height = 8 },
        .type = .{ .panel = .{ .spacing = 0, .direction = .vertical } },
        .layout = .{ .x = .shrinks, .y = .shrinks },
    });

    try eq(1, display.root.type.panel.children.items.len);
    const child = try panel.add(.{
        .name = "menu_bg",
        .rect = .{ .x = 0, .y = 0, .width = 550, .height = 100 },
        .minimum = .{ .width = 300, .height = 130 },
        .layout = .{ .x = .fixed, .y = .fixed, .position = .float },
        .background = .{ .colour = .{ .r = 99, .g = 150, .b = 50, .a = 255 } },
        .style = .background,
        .type = .{ .rectangle = .{} },
    }, display);
    try eq(1, display.root.type.panel.children.items[0].type.panel.children.items.len);

    try eq(panel, display.findParent(child).?);
    try eq(&display.root, display.findParent(panel).?);
}

test "font_loading" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var display = try headless_display(allocator, io, 1000, 1600, 2);
    defer display.destroy();

    // Initial headless display font
    try expectEqual(4, display.fonts.items.len);
    const first_font = display.fonts.items[0];
    try expectEqual(first_font, display.font.default);

    try std.testing.expectError(error.ResourceNotFound, display.setDefaultFont("UnknownFont", .greek, .{}));
}

const std = @import("std");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const approxEqAbs = std.math.approxEqAbs;
const expectEqual = std.testing.expectEqual;
const assert = std.debug.assert;
const builtin = @import("builtin");

const zstbi = @import("zstbi");

const base62 = @import("resources").base62;
const Resources = @import("resources").Resources;
const Resource = @import("resources").Resource;
const Type = @import("resources").Type;

const engine = @import("engine.zig");
const sdl = engine.sdl;
const Animator = engine.Animator;
const Audio = @import("Audio.zig");
const Chunker = engine.Chunker;
const Clip = engine.Clip;
const Config = engine.Config;
const Error = engine.Error;
const Font = engine.Font;
const TextSize = engine.TextSize;
const Texture = engine.Texture;
const seconds = Animator.seconds;

const Theme = engine.Theme;
const Colour = engine.Colour;
const BoxLayout = engine.BoxLayout;
const CsvReader = engine.CsvReader;

const praxis = @import("praxis");
const Lang = @import("praxis").Lang;
const mixer = @import("mixer");

const Translation = @import("translator").Translation;
const StringBucket = @import("StringBucket.zig");

const random = praxis.random;
const seed = random.seed;

const Key = @import("keys.zig").Key;
const Event = @import("Event.zig");

const Entity = @import("Entity.zig");
const Background = Entity.Background;
const Fit = Entity.Fit;
const Label = Entity.Label;
const LayoutSize = Entity.LayoutSize;
const LayoutAlign = Entity.LayoutAlign;
const LayoutMode = Entity.LayoutMode;
const Rect = Entity.Rect;
const Scale = Entity.Scale;
const Size = Entity.Size;
const TextElement = Entity.TextElement;
const ToggleState = Entity.ToggleState;
const Vector = Entity.Vector;

const log = @import("log.zig");
const trace = log.trace;
const debug = log.debug;
const err = log.err;
const warn = log.warn;
const info = log.info;
const notice = log.notice;

const getTestConfig = engine.getTestConfig;
const headless_display = engine.headless_display;
const Token = @import("Token.zig");
const EntityParser = @import("EntityParser.zig");
const resources_sdl = @import("resources_sdl.zig");
const loadPreferenceData = resources_sdl.loadPreferenceData;
const deletePreferenceData = resources_sdl.deletePreferenceData;
const savePreferenceData = resources_sdl.savePreferenceData;
