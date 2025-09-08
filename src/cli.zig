const std = @import("std");
const builtin = @import("builtin");

pub const MAX_COMMANDS: u8 = 10;
pub const MAX_OPTIONS: u8 = 20;

const Byte: type = u8;
const Slice: type = []const Byte;
const Slices: type = []const Slice;

// Structure to represent the type of command
pub const command: type = struct {
    name: Slice,
    func: fnType,
    req: Slices = &.{},
    opt: Slices = &.{},

    const fnType = *const fn ([]const option) bool;
};

pub const option: type = struct {
    name: Slice,
    func: ?fnType = null,
    short: Byte,
    long: Slice,
    value: Slice = "",

    const fnType = *const fn (Slice) bool;
};

// Possible errors during CLI
pub const Error = error{
    NoArgsProvided,
    UnknownCommand,
    UnknownOption,
    MissingRequiredOption,
    UnexpectedArgument,
    CommandExecutionFailed,
    TooManyCommands,
    TooManyOptions,
};

pub fn start(commands: []const command, options: []const option, debug: bool) !void {
    if (commands.len > MAX_COMMANDS) {
        return Error.TooManyCommands;
    }

    if (options.len > MAX_OPTIONS) {
        return Error.TooManyOptions;
    }

    // General-Purpose allocator
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    try startWithArgs(commands, options, args, debug);
}

pub fn startWithArgs(commands: []const command, options: []const option, args: anytype, debug: bool) !void {
    if (args.len < 2) {
        const stdout_file = std.fs.File.stdout();

        var buffer: [1024]u8 = undefined;
        var writer = stdout_file.writer(&buffer);

        try writer.interface.print("Usage: zig-cli <command> [options]\n", .{});
        try writer.interface.print("Try 'zig-cli help' for more information.\n", .{});

        try writer.interface.flush();
        return;
    }

    const command_name = args[1];
    var detected_command: ?command = null;

    for (commands) |cmd| {
        if (std.mem.eql(u8, cmd.name, command_name)) {
            detected_command = cmd;
            break;
        }
    }

    if (detected_command == null) {
        if (debug) std.debug.print("Unknown command: {s}\n", .{command_name});
        return Error.UnknownCommand;
    }

    const cmd = detected_command.?;

    if (debug) std.debug.print("Detected Command: {s}\n", .{cmd.name});

    // Allocate memory for detected options based on remaining arguments
    var detected_options: [MAX_OPTIONS]option = undefined;
    var detected_len: usize = 0;
    var i: usize = 2;

    // Parsing options
    while (i < args.len) {
        const arg = args[i];

        if (std.mem.startsWith(u8, arg, "-")) {
            const option_name = if (std.mem.startsWith(u8, arg[1..], "-")) arg[2..] else arg[1..];
            var matched_option: ?option = null;

            for (options) |opt| {
                if (std.mem.eql(u8, option_name, opt.long) or (option_name.len == 1 and option_name[0] == opt.short)) {
                    matched_option = opt;
                    break;
                }
            }

            if (matched_option == null) {
                if (debug) std.debug.print("Unknown Option: {s}\n", .{arg});
                return Error.UnknownOption;
            }

            var opt = matched_option.?;

            //Detect the value for the option
            if (i + 1 < args.len and !std.mem.startsWith(u8, args[i + 1], "-")) {
                opt.value = args[i + 1];
                i += 1;
            } else {
                opt.value = "";
            }

            if (detected_len >= MAX_OPTIONS) {
                return Error.TooManyOptions;
            }

            detected_options[detected_len] = opt;
            detected_len += 1;
        } else {
            if (debug) std.debug.print("Unexpected Argument: {s}\n", .{arg});
            return Error.UnexpectedArgument;
        }

        i += 1;
    }

    const used_options = detected_options[0..detected_len];

    // Ensure all required options for the detected command are provided
    for (cmd.req) |req_option| {
        var found: bool = false;

        for (used_options) |opt| {
            if (std.mem.eql(u8, req_option, opt.name)) {
                found = true;
                break;
            }
        }

        if (!found) {
            if (debug) std.debug.print("Missing required option: {s}\n", .{req_option});
            return Error.MissingRequiredOption;
        }
    }

    // Execute the command's associated function with the detected options
    if (!cmd.func(used_options)) {
        return Error.CommandExecutionFailed;
    } else {
        // Execute option functions
        for (used_options) |opt| {
            if (opt.func == null) {
                continue;
            }

            const result: bool = opt.func.?(opt.value);

            if (!result) {
                if (debug) std.debug.print("Option function execution failed: {s}\n", .{opt.name});
                return Error.CommandExecutionFailed;
            }
        }
    }

    if (debug) std.debug.print("Command executed successfully!: {s}\n", .{cmd.name});
}
