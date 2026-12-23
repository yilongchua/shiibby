import Darwin
import Foundation

/// Facts that together identify one process. A PID alone is reused by macOS,
/// so it is never enough to decide to close something.
struct ProcessIdentity: Equatable {
    /// Microseconds since 1970, as recorded by the kernel at fork.
    let startTime: Int64
    let arguments: [String]
}

/// Seam so tests never depend on real processes.
protocol ProcessInspecting {
    /// nil when the process is gone or can't be inspected.
    func identity(of pid: pid_t) -> ProcessIdentity?
}

struct SystemProcessInspector: ProcessInspecting {
    func identity(of pid: pid_t) -> ProcessIdentity? {
        guard pid > 0, let before = startTime(of: pid), let arguments = arguments(of: pid),
              // Same process before and after reading the arguments.
              startTime(of: pid) == before else { return nil }
        return ProcessIdentity(startTime: before, arguments: arguments)
    }

    private func startTime(of pid: pid_t) -> Int64? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0,
              info.kp_proc.p_pid == pid else { return nil }
        let start = info.kp_proc.p_starttime
        return Int64(start.tv_sec) * 1_000_000 + Int64(start.tv_usec)
    }

    /// KERN_PROCARGS2 layout: argc, executable path, NUL padding, then argc
    /// NUL-terminated arguments (the environment follows and is ignored).
    private func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, u_int(mib.count), &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
        let bytes = buffer[0..<size]
        let argc = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })

        guard let pathEnd = bytes[4...].firstIndex(of: 0),
              var index = bytes[pathEnd...].firstIndex(where: { $0 != 0 }) else { return nil }
        var out: [String] = []
        while out.count < argc {
            guard index < size, let end = bytes[index...].firstIndex(of: 0) else { return nil }
            out.append(String(decoding: bytes[index..<end], as: UTF8.self))
            index = end + 1
        }
        return out
    }
}
