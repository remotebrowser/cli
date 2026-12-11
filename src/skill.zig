//! The Remote Browser skill: which tools on this computer load skills, where, and how to install and remove it.

const std = @import("std");

const Allocator = std.mem.Allocator;

pub const default_url = "https://remotebrowser.ai/skills/remote-browser/SKILL.md";
pub const dir_name = "remote-browser";
pub const file_name = "SKILL.md";

pub const Agent = struct {
    id: []const u8,
    name: []const u8,
    home_subdir: []const u8,
    override: ?EnvOverride = null,
    install_markers: []const []const u8 = &.{"."},
    skills_subdir: []const u8 = "skills",

    const EnvOverride = struct { variable: []const u8, subdir: []const u8 = "." };
};

pub const agents = [_]Agent{
    // ~/.gemini is also the directory of Gemini CLI, which does not read ~/.gemini/config/skills.
    .{
        .id = "antigravity",
        .name = "Antigravity",
        .home_subdir = ".gemini",
        .install_markers = &.{ "antigravity", "antigravity-ide", "antigravity-cli", "config" },
        .skills_subdir = "config/skills",
    },
    .{ .id = "claude-code", .name = "Claude Code", .home_subdir = ".claude", .override = .{ .variable = "CLAUDE_CONFIG_DIR" } },
    .{ .id = "cline", .name = "Cline", .home_subdir = ".cline" },
    .{ .id = "codex", .name = "Codex", .home_subdir = ".codex", .override = .{ .variable = "CODEX_HOME" } },
    .{ .id = "grok", .name = "Grok Build", .home_subdir = ".grok", .override = .{ .variable = "GROK_HOME" } },
    .{ .id = "hermes-agent", .name = "Hermes Agent", .home_subdir = ".hermes", .override = .{ .variable = "HERMES_HOME" } },
    .{
        .id = "opencode",
        .name = "OpenCode",
        .home_subdir = ".config/opencode",
        .override = .{ .variable = "XDG_CONFIG_HOME", .subdir = "opencode" },
    },
    .{ .id = "pi", .name = "Pi", .home_subdir = ".pi", .skills_subdir = "agent/skills" },
};

pub const agent_names = names: {
    var text: []const u8 = "";
    for (agents, 0..) |agent, i| {
        const separator = if (i == 0) "" else if (i == agents.len - 1) " or " else ", ";
        text = text ++ separator ++ agent.id;
    }
    break :names text;
};

pub const agent_choices = choices: {
    var text: []const u8 = "";
    for (agents, 0..) |agent, i| text = text ++ (if (i == 0) "" else ", ") ++ "'" ++ agent.id ++ "'";
    break :choices text;
};

pub fn findAgent(id: []const u8) ?*const Agent {
    for (&agents) |*agent| {
        if (std.mem.eql(u8, agent.id, id)) return agent;
    }
    return null;
}

pub const Env = struct {
    home: ?[]const u8,
    vars: ?*const std.process.EnvMap,
};

pub const Target = struct {
    owner: union(enum) { agent: *const Agent, custom_dir },
    dir: []const u8,

    pub fn filePath(target: Target, arena: Allocator) Allocator.Error![]const u8 {
        return std.fs.path.join(arena, &.{ target.dir, file_name });
    }
};

pub const Error = error{ NoHomeDir, OutOfMemory };

pub fn agentTarget(arena: Allocator, env: Env, agent: *const Agent) Error!Target {
    const dir = try std.fs.path.join(arena, &.{ try agentDir(arena, env, agent), agent.skills_subdir, dir_name });
    return .{ .owner = .{ .agent = agent }, .dir = dir };
}

pub fn customTarget(arena: Allocator, skills_dir: []const u8) Allocator.Error!Target {
    return .{ .owner = .custom_dir, .dir = try std.fs.path.join(arena, &.{ skills_dir, dir_name }) };
}

pub const Scope = enum { installed, every };

pub fn agentTargets(arena: Allocator, env: Env, scope: Scope) Error![]const Target {
    var targets: std.ArrayList(Target) = .empty;
    for (&agents) |*agent| {
        if (scope == .installed and !try isInstalled(arena, env, agent)) continue;
        try targets.append(arena, try agentTarget(arena, env, agent));
    }
    return targets.items;
}

fn agentDir(arena: Allocator, env: Env, agent: *const Agent) Error![]const u8 {
    if (agent.override) |override| {
        if (env.vars) |vars| {
            if (vars.get(override.variable)) |value| {
                // The XDG spec says to ignore a relative path, and the others are no better.
                if (std.fs.path.isAbsolute(value)) return std.fs.path.join(arena, &.{ value, override.subdir });
            }
        }
    }
    const home = env.home orelse return error.NoHomeDir;
    if (home.len == 0) return error.NoHomeDir;
    return std.fs.path.join(arena, &.{ home, agent.home_subdir });
}

fn isInstalled(arena: Allocator, env: Env, agent: *const Agent) Error!bool {
    const dir = try agentDir(arena, env, agent);
    for (agent.install_markers) |marker| {
        if (isDirectory(try std.fs.path.join(arena, &.{ dir, marker }))) return true;
    }
    return false;
}

fn isDirectory(path: []const u8) bool {
    var dir = std.fs.cwd().openDir(path, .{}) catch return false;
    dir.close();
    return true;
}

pub fn isValid(text: []const u8) bool {
    if (!std.mem.startsWith(u8, text, "---\n") and !std.mem.startsWith(u8, text, "---\r\n")) return false;
    return std.mem.indexOf(u8, text, "\nname: " ++ dir_name) != null;
}

pub fn install(arena: Allocator, target: Target, text: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var file = try std.fs.cwd().atomicFile(try target.filePath(arena), .{
        .mode = 0o644,
        .make_path = true,
        .write_buffer = &buffer,
    });
    defer file.deinit();
    try file.file_writer.interface.writeAll(text);
    try file.finish();
}

/// Deletes only the file that `install` writes, and returns false when it was not there.
pub fn remove(arena: Allocator, target: Target) !bool {
    std.fs.cwd().deleteFile(try target.filePath(arena)) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    std.fs.cwd().deleteDir(target.dir) catch |err| switch (err) {
        error.DirNotEmpty => {},
        else => return err,
    };
    return true;
}

const testing = std.testing;

test isValid {
    try testing.expect(isValid("---\nname: remote-browser\ndescription: x\n---\n"));
    try testing.expect(isValid("---\r\nname: remote-browser\r\n---\r\n"));
    try testing.expect(!isValid("<!DOCTYPE html><title>Sign in to Wi-Fi</title>"));
    try testing.expect(!isValid("---\nname: another-skill\n---\n"));
}

test agentTargets {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const home = try tmp.dir.realpathAlloc(arena, ".");
    const env: Env = .{ .home = home, .vars = null };

    try testing.expectEqual(0, (try agentTargets(arena, env, .installed)).len);
    try testing.expectEqual(agents.len, (try agentTargets(arena, env, .every)).len);

    try tmp.dir.makePath(".gemini");
    try tmp.dir.makePath(".pi");
    const found = try agentTargets(arena, env, .installed);
    try testing.expectEqual(1, found.len);
    try testing.expectEqualStrings("pi", found[0].owner.agent.id);
    try testing.expectEqualStrings(try std.fs.path.join(arena, &.{ home, ".pi/agent/skills/remote-browser" }), found[0].dir);

    try tmp.dir.makePath(".gemini/antigravity");
    try testing.expectEqual(2, (try agentTargets(arena, env, .installed)).len);

    try testing.expectError(error.NoHomeDir, agentTargets(arena, .{ .home = null, .vars = null }, .every));
}

test "an absolute override moves the agent, a relative one does not" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var vars: std.process.EnvMap = .init(testing.allocator);
    defer vars.deinit();
    try vars.put("XDG_CONFIG_HOME", "/xdg");
    try vars.put("CODEX_HOME", "relative");
    const env: Env = .{ .home = "/home/me", .vars = &vars };

    const opencode = try agentTarget(arena, env, findAgent("opencode").?);
    try testing.expectEqualStrings("/xdg/opencode/skills/remote-browser", opencode.dir);
    const codex = try agentTarget(arena, env, findAgent("codex").?);
    try testing.expectEqualStrings("/home/me/.codex/skills/remote-browser", codex.dir);
}

test "remove keeps other files and the directory that holds them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const target = try customTarget(arena, try tmp.dir.realpathAlloc(arena, "."));

    try install(arena, target, "old");
    try install(arena, target, "new");
    try testing.expectEqualStrings("new", try tmp.dir.readFileAlloc(arena, "remote-browser/SKILL.md", 64));
    try tmp.dir.writeFile(.{ .sub_path = "remote-browser/notes.md", .data = "mine" });

    try testing.expect(try remove(arena, target));
    try testing.expect(!try remove(arena, target));
    try tmp.dir.access("remote-browser/notes.md", .{});
}
