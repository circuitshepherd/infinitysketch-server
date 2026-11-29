import Foundation
#if canImport(WinSDK)
import WinSDK
#endif

/// Keeps THIS machine from its idle standby while it is held (`AgentWork`), through the
/// platform's own request for it — the one a media player makes. It stops the IDLE timer only:
/// a closed lid, the power button and "Sleep" from the menu still put the machine to sleep, and
/// the display may still turn off.
///
/// - macOS: `ProcessInfo.beginActivity(.idleSystemSleepDisabled)`; shown by
///   `pmset -g assertions` as PreventUserIdleSystemSleep under this process.
/// - Windows: a power request (`PowerCreateRequest` / `PowerSetRequest`), system-required and
///   execution-required (the second is what a Modern Standby machine honours); shown by
///   `powercfg /requests`. Handle-based on purpose: `SetThreadExecutionState` belongs to the
///   calling THREAD, and this is called from whichever thread the concurrency pool runs it on.
/// - Linux: `systemd-inhibit --what=idle`, held by a child process for as long as the work goes
///   on — `systemd-inhibit … tail --pid=<server> -f /dev/null`, so the inhibitor also ends with
///   the server however it ends, a crash included. On a host without systemd nothing is held, and
///   the log says so once. Shown by `systemd-inhibit --list`.
///
/// Only `main.swift` creates one. The library's default is `NoHostAwake`, so a test that calls a
/// tool does not change the power state of the machine running the suite.
public final class SystemHostAwake: HostAwake, @unchecked Sendable {
    public static let reason = "infsketch-server: an agent is working on a drawing"

    private let lock = NSLock()
    #if canImport(Darwin)
    private var activity: (any NSObjectProtocol)?
    #elseif canImport(WinSDK)
    private var request: HANDLE?
    private var isSet = false
    /// The request's reason, as the system shows it. Kept for the life of the process: the
    /// request refers to it.
    nonisolated(unsafe) private static let reasonText: UnsafeMutablePointer<WCHAR> = {
        let units = Array(reason.utf16) + [0]
        let buffer = UnsafeMutablePointer<WCHAR>.allocate(capacity: units.count)
        buffer.initialize(from: units, count: units.count)
        return buffer
    }()
    #elseif os(Linux)
    private var inhibitor: Process?
    private var reportedMissing = false
    /// Where `systemd-inhibit` is, searched on PATH (nil: not this host).
    static func inhibitExecutable(path: String? = ProcessInfo.processInfo.environment["PATH"]) -> String? {
        for dir in (path ?? "/usr/bin:/bin").split(separator: ":") {
            let candidate = "\(dir)/systemd-inhibit"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }
    /// The inhibitor's arguments: idle only, as on the other platforms, for as long as `pid` runs.
    static func inhibitArguments(pid: Int32) -> [String] {
        ["--what=idle", "--who=infsketch-server", "--why=\(reason)", "--mode=block",
         "tail", "--pid=\(pid)", "-f", "/dev/null"]
    }
    #endif

    public init() {}

    public static var isSupported: Bool {
        #if canImport(Darwin) || canImport(WinSDK)
        return true
        #elseif os(Linux)
        return inhibitExecutable() != nil
        #else
        return false
        #endif
    }

    public func hold() {
        lock.lock(); defer { lock.unlock() }
        #if canImport(Darwin)
        guard activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(
            options: .idleSystemSleepDisabled, reason: Self.reason)
        ServerLog.timed("[power] this machine's idle standby is held off")
        #elseif canImport(WinSDK)
        guard !isSet else { return }
        if request == nil {
            var context = REASON_CONTEXT()
            context.Version = 0            // POWER_REQUEST_CONTEXT_VERSION
            context.Flags = 0x1            // POWER_REQUEST_CONTEXT_SIMPLE_STRING
            context.Reason.SimpleReasonString = Self.reasonText
            guard let handle = PowerCreateRequest(&context), handle != INVALID_HANDLE_VALUE else {
                ServerLog.timed("[power] could not create a power request (error \(GetLastError())); this machine may go to standby while an agent works")
                return
            }
            request = handle
        }
        // Both calls return a plain `Bool` in Swift's import (compiled and run on Windows 11,
        // 2026-11-15: both true on an S3 desktop). Held when either took: system-required is
        // the classic standby's, execution-required a Modern Standby machine's. Not set after a
        // refusal, so the next work period asks again — and the log does not claim a hold.
        let systemHeld = PowerSetRequest(request, PowerRequestSystemRequired)
        let systemError: DWORD = systemHeld ? 0 : GetLastError()
        let executionHeld = PowerSetRequest(request, PowerRequestExecutionRequired)
        guard systemHeld || executionHeld else {
            ServerLog.timed("[power] the power request was refused (error \(systemError)); this machine may go to standby while an agent works")
            return
        }
        isSet = true
        ServerLog.timed("[power] this machine's idle standby is held off")
        #elseif os(Linux)
        guard inhibitor == nil else { return }
        guard let executable = Self.inhibitExecutable() else {
            if !reportedMissing {
                reportedMissing = true
                ServerLog.timed("[power] no systemd-inhibit on this host; its idle standby is not held off while an agent works")
            }
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Self.inhibitArguments(pid: ProcessInfo.processInfo.processIdentifier)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            inhibitor = process
            ServerLog.timed("[power] this machine's idle standby is held off")
        } catch {
            ServerLog.timed("[power] systemd-inhibit could not be started (\(error)); this machine may go to standby while an agent works")
        }
        #endif
    }

    public func release() {
        lock.lock(); defer { lock.unlock() }
        #if canImport(Darwin)
        guard let held = activity else { return }
        ProcessInfo.processInfo.endActivity(held)
        activity = nil
        ServerLog.timed("[power] released")
        #elseif canImport(WinSDK)
        guard isSet else { return }
        _ = PowerClearRequest(request, PowerRequestSystemRequired)
        _ = PowerClearRequest(request, PowerRequestExecutionRequired)
        isSet = false
        ServerLog.timed("[power] released")
        #elseif os(Linux)
        guard let process = inhibitor else { return }
        if process.isRunning { process.terminate() }
        inhibitor = nil
        ServerLog.timed("[power] released")
        #endif
    }
}
