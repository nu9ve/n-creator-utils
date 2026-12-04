import Darwin
import Foundation

/// Resident memory and accumulated CPU time (user + system) of a process at one moment (§5.1).
public struct BenchProcessSample: Sendable, Hashable {
    public var rssBytes: UInt64
    public var cpuMs: UInt64

    public init(rssBytes: UInt64, cpuMs: UInt64) {
        self.rssBytes = rssBytes
        self.cpuMs = cpuMs
    }
}

extension Bench {
    /// `source.tool` of the runs this package measures.
    public static let tool = "Nu9veBench 1"

    /// §4 for this device: never its name, the user or a serial number.
    ///
    /// - macOS: `hw.model`, `machdep.cpu.brand_string`, `hw.memsize`, `macOS 26.1`.
    /// - iOS: `hw.machine` (`iPhone17,1`) as the model, the chip when the system gives it without entitlements
    ///   (null otherwise), `hw.memsize`, `iOS 26.1`.
    /// - iOS Simulator: its own machine key, so its runs are never compared as the Mac's or the phone's:
    ///   `iPhone17,1 (Simulator)` from `SIMULATOR_MODEL_IDENTIFIER`, the host's chip and memory, `iOS Simulator 26.1`.
    public static func machine() -> BenchMachine {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var number = "\(version.majorVersion).\(version.minorVersion)"
        if version.patchVersion != 0 { number += ".\(version.patchVersion)" }
        #if arch(arm64)
        let arch: String? = "aarch64"
        #elseif arch(x86_64)
        let arch: String? = "x86_64"
        #else
        let arch: String? = nil
        #endif
        let cores = ProcessInfo.processInfo.processorCount
        let memory = sysctlUInt64("hw.memsize").flatMap { $0 > 0 ? $0 : nil }
        #if os(macOS)
        let model = sysctlString("hw.model"), os = "macOS \(number)"
        #elseif targetEnvironment(simulator)
        let identifier = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"].flatMap { $0.isEmpty ? nil : $0 }
        let model: String? = identifier.map { "\($0) (Simulator)" } ?? "Simulator"
        let os = "iOS Simulator \(number)"
        #else
        let model = sysctlString("hw.machine"), os = "iOS \(number)"
        #endif
        return BenchMachine(model: model.map { String($0.prefix(128)) }, chip: sysctlString("machdep.cpu.brand_string").map { String($0.prefix(128)) },
                            cpuCores: cores > 0 ? cores : nil, memoryBytes: memory, os: os, arch: arch)
    }

    /// Resident memory and accumulated CPU time of `pid` (this process when nil), or nil when it cannot be read.
    ///
    /// macOS: `proc_pid_rusage` (`ri_resident_size`, the CPU times in Mach units converted with `mach_timebase_info`),
    /// for any process the caller may inspect. iOS: `task_info(TASK_VM_INFO)` and the process CPU clock, only for
    /// this process (another `pid` gives nil).
    public static func processSample(pid: Int32? = nil) -> BenchProcessSample? {
        #if os(macOS)
        guard let info = rusage(pid: pid ?? getpid()) else { return nil }
        let units = info.ri_user_time &+ info.ri_system_time
        return BenchProcessSample(rssBytes: info.ri_resident_size, cpuMs: machToNanos(units) / 1_000_000)
        #else
        if let pid, pid != getpid() { return nil }
        guard let info = taskVMInfo() else { return nil }
        return BenchProcessSample(rssBytes: info.resident_size, cpuMs: clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) / 1_000_000)
        #endif
    }

    /// The highest physical footprint this process has had since it started (what Activity Monitor shows as its
    /// memory), for `peak_memory` with `measure: "footprint"`. macOS: `ri_lifetime_max_phys_footprint`; iOS:
    /// `ledger_phys_footprint_peak`. A lifetime peak: measure in a fresh process for the peak of one run alone.
    public static func peakFootprint() -> UInt64? {
        #if os(macOS)
        guard let info = rusage(pid: getpid()), info.ri_lifetime_max_phys_footprint > 0 else { return nil }
        return info.ri_lifetime_max_phys_footprint
        #else
        guard let info = taskVMInfo(), info.ledger_phys_footprint_peak > 0 else { return nil }
        return UInt64(info.ledger_phys_footprint_peak)
        #endif
    }

    // MARK: - System calls

    #if os(macOS)
    static func rusage(pid: Int32) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return rc == 0 ? info : nil
    }

    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var base = mach_timebase_info_data_t()
        guard mach_timebase_info(&base) == KERN_SUCCESS, base.denom != 0 else { return (1, 1) }
        return (UInt64(base.numer), UInt64(base.denom))
    }()

    /// Mach absolute time units to nanoseconds, without overflow (they are not nanoseconds on Apple silicon).
    static func machToNanos(_ units: UInt64) -> UInt64 {
        let (high, low) = units.multipliedFullWidth(by: timebase.numer)
        guard high < timebase.denom else { return .max }
        return timebase.denom.dividingFullWidth((high, low)).quotient
    }
    #else
    static func taskVMInfo() -> task_vm_info_data_t? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let rc = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return rc == KERN_SUCCESS ? info : nil
    }
    #endif

    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let text = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            .trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    static func sysctlUInt64(_ name: String) -> UInt64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0, size == MemoryLayout<UInt64>.size else { return nil }
        return value
    }
}
