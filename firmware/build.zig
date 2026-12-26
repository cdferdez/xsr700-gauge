const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const core = b.addModule("core", .{
        .root_source_file = b.path("src/core/core.zig"),
        .target = target,
        .optimize = optimize,
    });
    core.addAnonymousImport("yamaha5_vectors", .{ .root_source_file = b.path("testdata/yamaha5_vectors.json") });

    const bike_name = b.option([]const u8, "bike", "Folder in ../bikes/ to build for (default: xsr700_2025)") orelse "xsr700_2025";
    const bike = b.createModule(.{
        .root_source_file = b.path("src/bike.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "core", .module = core }},
    });
    bike.addAnonymousImport("bike_spec", .{ .root_source_file = b.path(b.fmt("../bikes/{s}/bike.zon", .{bike_name})) });

    const lvgl = try addLvgl(b, target, optimize, b.path("src/sim"));

    const ui = b.createModule(.{
        .root_source_file = b.path("src/ui/ui.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "lvgl", .module = lvgl.api }},
    });

    const sim = b.addExecutable(.{
        .name = "gauge-sim",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/sim/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "core", .module = core },
                .{ .name = "bike", .module = bike },
                .{ .name = "lvgl", .module = lvgl.api },
                .{ .name = "ui", .module = ui },
            },
        }),
    });
    sim.root_module.linkLibrary(lvgl.lib);
    b.installArtifact(sim);

    const run = b.addRunArtifact(sim);
    run.step.dependOn(b.getInstallStep());
    run.addPassthruArgs();
    b.step("run", "Run the desktop gauge simulator").dependOn(&run.step);

    const test_step = b.step("test", "Run all tests");
    const core_tests = b.addTest(.{ .root_module = core });
    test_step.dependOn(&b.addRunArtifact(core_tests).step);
    const bike_tests = b.addTest(.{ .root_module = bike });
    test_step.dependOn(&b.addRunArtifact(bike_tests).step);
    const sim_tests = b.addTest(.{ .root_module = sim.root_module });
    test_step.dependOn(&b.addRunArtifact(sim_tests).step);

    const gen = b.addSystemCommand(&.{"python3"});
    gen.addFileArg(b.path("../tools/gen_vectors.py"));
    gen.addArg("testdata/yamaha5_vectors.json");
    gen.setCwd(b.path("."));
    b.step("vectors", "Regenerate testdata/ from tools/gen_vectors.py").dependOn(&gen.step);
}

const Lvgl = struct {
    lib: *std.Build.Step.Compile,
    api: *std.Build.Module,
};

/// LVGL has no build.zig, so its C sources are compiled here as a static
/// library, and lvgl.h is translated into a Zig module.
fn addLvgl(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, conf_dir: std.Build.LazyPath) !Lvgl {
    const dep = b.dependency("lvgl", .{});

    const lib = b.addLibrary(.{
        .name = "lvgl",
        .linkage = .static,
        .root_module = b.createModule(.{
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    lib.root_module.addIncludePath(conf_dir);
    lib.root_module.addCMacro("LV_CONF_INCLUDE_SIMPLE", "1");
    lib.root_module.linkSystemLibrary("SDL2", .{});
    lib.root_module.addCSourceFiles(.{ .root = dep.path("src"), .files = try cFilesIn(b, dep, "src") });

    const api = b.addTranslateC(.{
        .root_source_file = dep.path("lvgl.h"),
        .target = target,
        .optimize = optimize,
    });
    api.addIncludePath(conf_dir);
    api.defineCMacro("LV_CONF_INCLUDE_SIMPLE", "1");

    return .{ .lib = lib, .api = api.createModule() };
}

fn cFilesIn(b: *std.Build, dep: *std.Build.Dependency, sub_path: []const u8) ![]const []const u8 {
    const io = b.graph.io;
    var dir = try dep.builder.root.openDir(io, sub_path, .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walk(b.allocator);
    defer walker.deinit();

    var files: std.ArrayList([]const u8) = .empty;
    while (try walker.next(io)) |entry| {
        if (entry.kind == .file and std.mem.endsWith(u8, entry.basename, ".c")) {
            try files.append(b.allocator, b.dupe(entry.path));
        }
    }
    return files.items;
}
