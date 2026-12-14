/// Not ideal to use a global, but it works for now.
var global_config:engine.Config = undefined;

/// Initialise a resource bundle modified to use the SDL API to
/// accommodate platform specific file paths and API's.
pub fn init(gpa: Allocator, io: std.Io, config:*const engine.Config,) Allocator.Error!Resources {
    global_config = config.*;
    var bundle: Resources = try .init(gpa, io);
    bundle.vtable.load = &load;
    bundle.vtable.read = &read;
    return bundle;
}

/// Custom resources `load()` function to allow overriding `loadBundle()`
/// functionality with the SDL file API on android.
pub fn load(
    bundle: *Resources,
    gpa: Allocator,
    io: std.Io,
    dir: std.Io.Dir,
    path: []const u8,
    filter: ?*const fn ([]const u8, Resources.Type) bool,
) Resources.Error!void {
    const start = std.Io.Timestamp.now(io, .real).toMilliseconds();
    
    const pathz = try gpa.dupeSentinel(u8, path, 0);
    defer gpa.free(pathz);

    var stat: sdl.SDL_PathInfo = undefined;
    if (!sdl.SDL_GetPathInfo(pathz.ptr, &stat)) {
        return error.FileNotFound;
    }

    switch (stat.type) {
        sdl.SDL_PATHTYPE_FILE => {
            // Try to load bundle from current/default path.
            if (loadBundleSdl(bundle, path)) |loaded| {
                if (loaded) {
                    const end = std.Io.Timestamp.now(io, .real).toMilliseconds();
                    info("initResourcesSdl() Resource list loaded from bundle '{s}' in {d}ms.", .{ path, end - start });
                    return;
                }
            } else |e| {
                warn("initResourcesSdl() did not load bundle filename '{s}'. {any}", .{ path, e });
            }

            // Try and find bundle in alternate locations
            if (try find_base_folder(gpa, path)) |bf| {
                defer gpa.free(bf);
                info("find_base_folder returned: {s}", .{bf});

                if (loadBundleSdl(bundle, bf)) |loaded| {
                    if (loaded) {
                        const end = std.Io.Timestamp.now(io, .real).toMilliseconds();
                        info("Resource list loaded from {s} in {d}ms.", .{ bf, end - start });
                        return;
                    }
                } else |e| {
                    if (e == error.OutOfMemory) {
                        return error.OutOfMemory;
                    } else {
                        warn("loadBundleSdl failed. {any}", .{e});
                        return e;
                    }
                }
            }
            err("initResourcesSdl() could not find bundle '{s}'.", .{path});
        },
        sdl.SDL_PATHTYPE_DIRECTORY => {
            if (bundle.internalLoadDirectory(gpa, io, dir, path, filter)) |loaded| {
                if (loaded) {
                    const end = std.Io.Timestamp.now(io, .real).toMilliseconds();
                    info("load() Dev Resource folder loaded from '{any}' in {d}ms.", .{ path, end - start });
                    return;
                } else {
                    err("No resources loaded into bundle from {any}", .{path});
                }
            } else |e| {
                err("initResourcesSdl() error loading repo from '{any}'. {any}", .{ path, e });
            }
        },
        else => {
            return error.FileNotFound;
        },
    }
}

/// Return the location of the read only applicaion base folder as long as
/// it contains the expected file resource.
fn find_base_folder(
    allocator: Allocator,
    expected_file: []const u8,
) Allocator.Error!?[]const u8 {

    // First check in the SDL reported base path.
    if (sdl.SDL_GetBasePath()) |sdl_base| {
        const base_path = std.mem.span(sdl_base);
        if (try make_sdl_file_path(allocator, base_path, expected_file)) |p| {
            info("Found Base Folder: {s} contains {s}", .{ p, expected_file });
            return p;
        } else {
            debug("SDL_GetBasePath(): {s} doesnt contain {s}", .{ base_path, expected_file });
        }
    }

    // Fall back to check in the SDL reported current path.
    if (sdl.SDL_GetCurrentDirectory()) |sdl_base| {
        const base_path = std.mem.span(sdl_base);
        if (try make_sdl_file_path(allocator, base_path, expected_file)) |p| {
            info("Found Base Folder: {s} contains {s}", .{ base_path, expected_file });
            return p;
        } else {
            debug("SDL_GetCurrentDirectory(): {s} doesnt contain {s}", .{ base_path, expected_file });
        }
    }

    return null;
}

fn guess_separator(base_folder: []const u8) u8 {
    if (std.mem.startsWith(u8, base_folder, "/")) {
        return '/';
    } else if (std.mem.startsWith(u8, base_folder, "\\")) {
        return '\\';
    } else if (std.mem.endsWith(u8, base_folder, "/")) {
        return '/';
    } else if (std.mem.endsWith(u8, base_folder, "\\")) {
        return '\\';
    }
    return '/';
}

/// Assumes base_folder has a trailing / provided by `SDL_GetBasePath()`
fn make_sdl_file_path(
    allocator: Allocator,
    base_folder: []const u8,
    expected_file: []const u8,
) Allocator.Error!?[]const u8 {
    // Make the folder/file path
    var buffer: std.ArrayList(u8) = .empty;
    try buffer.appendSlice(allocator, base_folder);
    if (!std.mem.endsWith(u8, base_folder, "/") and !std.mem.endsWith(u8, base_folder, "\\")) {
        try buffer.append(allocator, guess_separator(base_folder));
    }
    try buffer.appendSlice(allocator, expected_file);
    try buffer.append(allocator, 0);

    // Check if it exists
    var path_info: sdl.SDL_PathInfo = undefined;
    if (sdl.SDL_GetPathInfo(buffer.items[0..buffer.items.len].ptr, &path_info)) {
        trace("make_sdl_file_path() check file {s} exists return=true", .{buffer.items[0..buffer.items.len]});
        return try buffer.toOwnedSlice(allocator);
    }
    // Either the file doesn't exist or an error occurred
    trace("make_sdl_file_path() check file {s} exists return=false", .{buffer.items[0..buffer.items.len]});
    return null;
}

/// Returns an error if bundle was not loaded for any reason.
pub fn loadBundleSdl(
    self: *Resources,
    bundle_filename: []const u8,
) (Allocator.Error || Resources.Error)!bool {
    var buffer: [300:0]u8 = undefined;

    const bundle_filename_z: [:0]u8 = try self.arena.allocator().dupeSentinel(u8, bundle_filename, 0);
    errdefer self.arena.allocator().free(bundle_filename_z);

    const in = sdl.SDL_IOFromFile(bundle_filename_z.ptr, "rb");
    if (in == null) {
        err("Open bundle file via sdl failed: {s}", .{bundle_filename});
        return Resources.Error.ReadRepoFileFailed;
    }
    const input = in.?;
    defer _ = sdl.SDL_CloseIO(input);

    const b1 = try read_u8(input);
    const b2 = try read_u8(input);
    const b3 = try read_u8(input);
    if (b1 + 9 != b2) {
        err("Invalid bundle file: {s}", .{bundle_filename});
        return Resources.Error.ReadRepoFileFailed;
    }
    if (b1 + 1 != b3) {
        err("Invalid bundle file: {s}", .{bundle_filename});
        return Resources.Error.ReadRepoFileFailed;
    }
    const entries = try read_u24(input);
    for (0..entries) |_| {
        var r = try Resource.create(self.arena.allocator());
        errdefer r.destroy(self.arena.allocator());
        const resource_type = try read_u8(input);
        r.resource = @fromBackingInt(@intCast(resource_type));
        r.uid = try read_u64(input);
        const size = try read_u32(input);
        const sentence_count = try read_u8(input);
        for (0..sentence_count) |_| {
            const name_len: u8 = try read_u8(input);
            try read_slice(input, buffer[0..name_len]);
            const text = try self.arena.allocator().dupe(u8, buffer[0..name_len]);
            try r.sentences.append(self.arena.allocator(), text);
        }
        const bundle_offset = try read_u64(input);

        r.location = .{
            .bundle = .{
                .bundle = undefined, //file, // normally a zig file handle
                .filename = try self.string_bucket.addZ(bundle_filename),
                .size = size,
                .offset = bundle_offset,
            },
        };

        try Resources.registerResource(self, r);
    }

    //try self.bundle_files.append(self.arena.allocator(), bundle_filename_z);
    return true;
}

fn read(
    _: *Resources,
    gpa: Allocator,
    io: std.Io,
    resource: *const Resource,
) Resources.Error![]const u8 {
    switch (resource.location) {
        .bundle => |*b| {
            return try sdlReadFileSlice(gpa, io, b.filename, b.offset, b.size);
        },
        .folder => |*f| {
            // Resource is a file named in a folder. Read as a file
            return try f.dir.readFileAlloc(io, f.filename, gpa, .unlimited);
        },
        else => {
            err("sdl_read_data called on resource without folder or bundle. {q} ", .{resource.sentences.last() orelse "",});
            return error.FileNotFound;
        },
    }
    return error.FileNotFound;
}

/// Read a slice a file using the SDL file API
fn sdlReadFileSlice(
    gpa: Allocator,
    io: std.Io,
    bundle_filename: []const u8,
    offset: usize,
    size: usize,
) (Allocator.Error||std.Io.Reader.Error)![]u8 {
    const bundle_filename_z = try gpa.dupeSentinel(u8, bundle_filename, 0);
    defer gpa.free(bundle_filename_z);

    var timer: TraceLoad = undefined;

    timer.init(io);
    const in = sdl.SDL_IOFromFile(bundle_filename_z.ptr, "rb");
    if (in == null) {
        err("Open bundle (to read from {d}) failed: {s}", .{ offset, bundle_filename });
        return std.Io.Reader.Error.ReadFailed;
    }
    const input = in.?;
    defer _ = sdl.SDL_CloseIO(input);
    timer.opened();

    if (sdl.SDL_SeekIO(input, @intCast(offset), sdl.SDL_IO_SEEK_SET) == -1) {
        err("Seek file failed: {s} {d} {d}", .{ bundle_filename, offset, size });
        return std.Io.Reader.Error.ReadFailed;
    }
    timer.seeked();

    const buffer = try gpa.alloc(u8, size);
    errdefer gpa.free(buffer);
    timer.alloced();

    if (sdl.SDL_ReadIO(input, buffer.ptr, buffer.len) == size) {
        timer.log(offset);
        return buffer;
    }
    err("SDL ReadIO from bundle file failed: {s}", .{bundle_filename});
    return std.Io.Reader.Error.ReadFailed;
}

inline fn read_u8(i: *sdl.SDL_IOStream) (Resources.Error)!u8 {
    var value: u8 = undefined;
    if (sdl.SDL_ReadU8(i, &value)) {
        return value;
    }
    err("SDL ReadIO from bundle file failed", .{});
    return Resources.Error.ReadRepoFileFailed;
}

inline fn read_u24(i: *sdl.SDL_IOStream) (Resources.Error)!u24 {
    const b1 = try read_u8(i);
    const b2 = try read_u8(i);
    const b3 = try read_u8(i);
    return b1 + (@as(u24, b2) << 8) + (@as(u24, b3) << 16);
}

inline fn read_u32(i: *sdl.SDL_IOStream) (Resources.Error)!u32 {
    var value: u32 = undefined;
    if (sdl.SDL_ReadU32LE(i, &value)) {
        return value;
    }
    err("SDL ReadIO from bundle file failed", .{});
    return Resources.Error.ReadRepoFileFailed;
}

inline fn read_u64(i: *sdl.SDL_IOStream) (Resources.Error)!u64 {
    var value: u64 = undefined;
    if (sdl.SDL_ReadU64LE(i, &value)) {
        return value;
    }
    err("SDL ReadIO from bundle file failed", .{});
    return Resources.Error.ReadRepoFileFailed;
}

inline fn read_slice(
    i: *sdl.SDL_IOStream,
    value: []u8,
) (Resources.Error)!void {
    if (sdl.SDL_ReadIO(i, value.ptr, value.len) == value.len) {
        return;
    }
    err("SDL ReadIO from bundle file failed", .{});
    return Resources.Error.ReadRepoFileFailed;
}

/// Load a preferences data file from the system standard preferences folder.
/// Returns null if the file does not exist. Release the data array after using.
pub fn deletePreferenceData(
    gpa: Allocator,
    config: *const engine.Config,
    filename: []const u8,
) error{OutOfMemory}!void {
    const preference_file = try getUserPreferencesPath(gpa, config, filename);
    defer gpa.free(preference_file);
    if (!sdl.SDL_GetPathInfo(preference_file.ptr, null)) return;
    _ = sdl.SDL_RemovePath(preference_file.ptr);
}

/// Load a preferences data file from the system standard preferences folder.
/// Fallback to check if the file is in the documents folder.
///
/// `filename` is the name of the file _without_ path information.
/// If the file does not yet exist, returns `null`. Release the data array after using.
pub fn loadPreferenceData(
    gpa: Allocator,
    config: *const engine.Config,
    filename: []const u8,
) error{ OutOfMemory, ResourceReadError }!?[]const u8 {
    const name = try getUserPreferencesPath(gpa, config, filename);
    defer gpa.free(name);

    if (load_folder_file_bytes(gpa, name)) |data| {
        if (data != null) {
            info("Loaded local file='{s}' len={d}", .{ name, data.?.len });
            return data.?;
        }
        debug("Local file not found. file='{s}'", .{name});
    } else |e| {
        warn("Read preferences file failed. file='{s}' error='{any}'", .{ name, e });
        return error.ResourceReadError;
    }

    const alt_name = try getUserDocumentsPath(gpa, filename);
    if (alt_name.len == 0) {
        info("local file not found. {s}", .{name});
        return null;
    }
    defer gpa.free(alt_name);

    debug("Fallback to loading file: {s}", .{alt_name});
    if (load_folder_file_bytes(gpa, alt_name)) |data| {
        if (data != null) {
            info("Fallback to documents folder: {s}", .{alt_name});
            return data;
        }
    } else |e| {
        warn("Read file failed. {s} {any}", .{ alt_name, e });
        return error.ResourceReadError;
    }

    // Preference file does not exist in preference or documents folder.
    info("local file not found. {s}", .{name});
    return null;
}

/// Get the system user documents folder. This folder and it's contents are
/// usuaally visible to the user. On Android this fails and returns "".
///
/// For example:
///
///  - /Users/user/Documents
///
fn getUserDocumentsPath(
    gpa: Allocator,
    filename: []const u8,
) error{OutOfMemory}![:0]const u8 {
    const path = sdl.SDL_GetUserFolder(sdl.SDL_FOLDER_DOCUMENTS);
    if (path == 0) {
        warn("No SDL_FOLDER_DOCUMENTS available", .{});
        return "";
    }
    const zpath = std.mem.sliceTo(path, 0);
    var file: std.ArrayList(u8) = .empty;
    try file.appendSlice(gpa, zpath);
    if (file.items[file.items.len - 1] != '/' and file.items[file.items.len - 1] != '\\')
        try file.append(gpa, guess_separator(zpath));
    try file.appendSlice(gpa, filename);
    return file.toOwnedSliceSentinel(gpa, 0);
}

/// Get the user application preferences folder. This folder and it's contents
/// are not usually visible to the user.
///
/// For example:
///
/// - /home/user/.local/share/My App
/// - /Users/user/Library/Application Support/My Company/My App
/// - C:\Users\user\AppData\Roaming\My Company\My App
///
/// On android, `config.app_org` and `config.app_name` are ignored.
///
/// https://github.com/libsdl-org/SDL/blob/930cd0dbf8d1b6fdc5b91711d8d71542c1df0960/src/filesystem/android/SDL_sysfilesystem.c#L41
///
fn getUserPreferencesPath(
    gpa: Allocator,
    config: *const engine.Config,
    filename: []const u8,
) error{OutOfMemory}![:0]const u8 {
    const app_org_z = try gpa.dupeSentinel(u8, config.app_org orelse default_org_name, 0);
    defer gpa.free(app_org_z);
    const app_name_z = try gpa.dupeSentinel(u8, config.app_name orelse default_app_name, 0);
    defer gpa.free(app_name_z);

    const path = sdl.SDL_GetPrefPath(app_org_z, app_name_z);
    const zpath = std.mem.sliceTo(path, 0);
    //info("Preference path: {s} -> {s}", .{ zpath, filename });

    var file: std.ArrayList(u8) = .empty;
    try file.appendSlice(gpa, zpath);
    if (file.items[file.items.len - 1] != '/' and file.items[file.items.len - 1] != '\\')
        try file.append(gpa, guess_separator(zpath));
    try file.appendSlice(gpa, filename);
    return file.toOwnedSliceSentinel(gpa, 0);
}

/// Return file contents, or null if file does not exist. `filename` must end with a 0
fn load_folder_file_bytes(
    gpa: Allocator,
    filename: [:0]const u8,
) error{ OutOfMemory, ResourceReadError }!?[]const u8 {
    _ = sdl.SDL_ClearError();
    // check if file exists:
    if (!sdl.SDL_GetPathInfo(filename.ptr, null)) return null;

    const in = sdl.SDL_IOFromFile(filename.ptr, "rb");
    if (in == null) {
        const sdl_error = sdl.SDL_GetError();
        if (sdl_error != null)
            err("Open file '{s}' failed. {s}", .{ filename, sdl_error })
        else
            err("Open file '{s}' failed", .{filename});
        return error.ResourceReadError;
    }
    const input = in.?;
    defer _ = sdl.SDL_CloseIO(input);

    var buffer = std.ArrayList(u8).empty;
    errdefer buffer.deinit(gpa);
    var block: [1024 * 5]u8 = undefined;
    _ = sdl.SDL_ClearError();
    while (true) {
        const l = sdl.SDL_ReadIO(input, &block, block.len);
        if (l > 0) {
            try buffer.appendSlice(gpa, block[0..l]);
            continue;
        }
        const f = sdl.SDL_GetError();
        if (f != null and f[0] != 0) {
            err("SDL ReadIO from file '{s}' failed: {s}", .{ filename, f });
            _ = sdl.SDL_ClearError();
            return error.ResourceReadError;
        }
        break;
    }

    const data = try buffer.toOwnedSlice(gpa);
    return data;
}

/// Output preference data to a file inside the OS's local app data folder.
///
/// Actual location is OS dependent, and may use `config.app_name` and
/// `config.app_org` to build the path according to OS conventions, i.e.
///
///  - /Users/user/Library/Application Support/Org Name/Program Name/
///  - C:\\Users\\user\\AppData\\Roaming\\Org Name\\Program Name\\
///  - /home/user/.local/share/My Program Name/
///
/// First writes data to a temporary file to ensure the data can be completely
/// written, then replaces the data file with the temporary file.
pub fn savePreferenceData(
    gpa: Allocator,
    io: std.Io,
    config: *const engine.Config,
    filename: []const u8,
    data: []const u8,
) error{ ResourceWriteError, OutOfMemory }!void {
    const app_org_z = try gpa.dupeSentinel(u8, config.app_org orelse default_org_name, 0);
    defer gpa.free(app_org_z);
    const app_name_z = try gpa.dupeSentinel(u8, config.app_name orelse default_app_name, 0);
    defer gpa.free(app_name_z);

    // SDL auto creates the preferences path if it does not yet exist.
    const path = sdl.SDL_GetPrefPath(app_org_z, app_name_z);
    const zpath = std.mem.sliceTo(path, 0);

    var folder = std.Io.Dir.openDirAbsolute(io, zpath, .{}) catch |e| {
        err("Open preferences folder failed. {t} {s}", .{ e, path });
        return error.ResourceWriteError;
    };

    var temp_filename: [30]u8 = undefined;
    random_string(&temp_filename);

    var file = folder.createFile(io, &temp_filename, .{}) catch |e| {
        err("Create temporary file failed. {t} {s}", .{ e, path });
        return error.ResourceWriteError;
    };
    defer file.close(io);
    file.writeStreamingAll(io, data) catch |e| {
        err("Write temporary failed. {t} {s}", .{ e, path });
        return error.ResourceWriteError;
    };
    trace("Created temporary file: {s}", .{temp_filename});

    folder.rename(&temp_filename, folder, filename, io) catch |f| {
        if (f == error.RenameError) {
            err("Update file failed. {t} (Failed: {s} -> {s})", .{ f, temp_filename, filename });
        }
        return error.ResourceWriteError;
    };
    info("Saved preferences data. (Moved {s} -> {s}{s}", .{
        temp_filename,
        zpath,
        filename,
    });
}

// Fill an array with random alphanumeric characters, A-Z, a-z, 0-9.
pub fn random_string(data: []u8) void {
    for (0..data.len) |i| {
        const x = random(26 + 26 + 10);
        data[i] = switch (x) {
            0...25 => 'a' + @as(u8, @intCast(x)),
            26...51 => 'A' + @as(u8, @intCast(x - 26)),
            else => '0' + @as(u8, @intCast(x - 26 - 26)),
        };
    }
}

/// Track the times for opening and reading a file resource.
pub const TraceLoad = struct {
    io: std.Io,
    start: i96,
    open: i96,
    seek: i96,
    alloc: i96,

    pub fn init(self: *TraceLoad, io: std.Io) void {
        self.io = io;
        self.start = std.Io.Timestamp.now(io, .real).toMilliseconds();
    }

    pub fn opened(self: *TraceLoad) void {
        self.open = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
    }

    pub fn seeked(self: *TraceLoad) void {
        self.seek = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
    }

    pub fn alloced(self: *TraceLoad) void {
        self.alloc = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
    }

    pub fn log(self: *TraceLoad, offset: usize) void {
        const readTime = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
        trace("readBundle open={d}ms seek={d}ms alloc={d}ms read={d}ms (offset={d})", .{
            self.open - self.start,
            self.seek - self.open,
            self.alloc - self.seek,
            readTime - self.alloc,
            offset,
        });
    }
};

test "load_save_preferences" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;

    seed(io);

    var app_name: [20]u8 = undefined;
    random_string(&app_name);

    const filename = "test_settings.cfg";
    const data = "file\ndata\nWould you like a cup of tea?";

    const test_config = try getTestConfig(io);
    try deletePreferenceData(gpa, &test_config, filename);
    const none = try loadPreferenceData(gpa, &test_config, filename);
    try expectEqual(null, none);

    try savePreferenceData(gpa, io, &test_config, filename, data);
    const read1 = try loadPreferenceData(gpa, &test_config, filename);
    try expect(read1 != null);
    defer gpa.free(read1.?);
    try expectEqualStrings(data, read1.?);

    const data2 = "file\ndata2";
    try savePreferenceData(gpa, io, &test_config, filename, data2);
    const read2 = try loadPreferenceData(gpa, &test_config, filename);
    try expect(read2 != null);
    defer gpa.free(read2.?);
    try expectEqualStrings(data2, read2.?);

    try deletePreferenceData(gpa, &test_config, filename);
}

const builtin = @import("builtin");

const std = @import("std");
const Allocator = std.mem.Allocator;
const expectEqualStrings = std.testing.expectEqualStrings;
const expectEqual = std.testing.expectEqual;
const expect = std.testing.expect;

const praxis = @import("praxis");
const random = praxis.random.random;
const seed = praxis.random.seed;

const engine = @import("engine.zig");
const sdl = engine.sdl;
const Display = engine.Display;
const log = @import("log.zig");
const err = log.err;
const warn = log.warn;
const info = log.info;
const debug = log.debug;
const trace = log.trace;
const default_app_name = engine.default_app_name;
const default_org_name = engine.default_org_name;

const resources = @import("resources");
const Resources = resources.Resources;
const Resource = resources.Resource;
const Type = resources.Type;

const getTestConfig = engine.getTestConfig;
