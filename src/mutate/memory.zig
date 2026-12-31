//! The memory that a process uses, for the limits of `mutate` and of its runner.
//!
//! The resident size does not count compressed or swapped pages. A process can keep
//! a small resident size while the system runs out of memory. So a limit uses the
//! physical footprint on macOS, and `VmRSS` plus `VmSwap` on Linux.

const builtin = @import("builtin");
const std = @import("std");

/// The memory of process `pid` in bytes. Zero when the process has ended.
pub fn footprint(pid: std.posix.pid_t) u64 {
    if (builtin.os.tag.isDarwin()) return darwinFootprint(pid);

    return linuxFootprint(pid);
}

/// `struct rusage_info_v2` from `<sys/resource.h>`.
const RusageInfo = extern struct {
    uuid: [16]u8,
    user_time: u64,
    system_time: u64,
    pkg_idle_wkups: u64,
    interrupt_wkups: u64,
    pageins: u64,
    wired_size: u64,
    resident_size: u64,
    phys_footprint: u64,
    rest: [10]u64,
};

const rusage_info_v2 = 2;
extern "c" fn proc_pid_rusage(pid: std.posix.pid_t, flavor: c_int, buffer: *RusageInfo) c_int;

fn darwinFootprint(pid: std.posix.pid_t) u64 {
    var info: RusageInfo = undefined;
    if (proc_pid_rusage(pid, rusage_info_v2, &info) != 0) return 0;

    return info.phys_footprint;
}

/// It uses system calls, because the driver does not link libc on Linux.
fn linuxFootprint(pid: std.posix.pid_t) u64 {
    const linux = std.os.linux;
    var path_buffer: [32]u8 = undefined;
    const path = std.mem.printSentinel(&path_buffer, "/proc/{d}/status", .{pid}, 0) catch return 0;
    const opened = linux.open(path, .{}, 0);
    if (linux.errno(opened) != .SUCCESS) return 0;
    const fd: linux.fd_t = @intCast(opened);
    defer _ = linux.close(fd);

    var buffer: [4096]u8 = undefined;
    const len = linux.read(fd, &buffer, buffer.len);
    if (linux.errno(len) != .SUCCESS) return 0;

    return (kibibytes(buffer[0..len], "VmRSS:") + kibibytes(buffer[0..len], "VmSwap:")) * 1024;
}

/// The number of the line of `/proc/<pid>/status` that starts with `name`.
pub fn kibibytes(status: []const u8, name: []const u8) u64 {
    const at = std.mem.find(u8, status, name) orelse return 0;
    var words = std.mem.tokenizeAny(u8, status[at + name.len ..], " \t\n");
    const number = words.next() orelse return 0;

    return std.fmt.parseInt(u64, number, 10) catch 0;
}
