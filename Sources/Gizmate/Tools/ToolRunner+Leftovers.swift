import Darwin
import Foundation

extension ToolRunner {
    /// Stops every process a run started that is still alive after the run's
    /// own process exited. A script that detached a `sleep 15; echo survived`
    /// kept it running with the person's access after the run, its timeout
    /// and its gizmo's deletion, where Gizmate could neither see nor stop it
    /// (tester1 round 6 N4).
    ///
    /// Two marks find them. The process group: `Process` starts its child as
    /// a group leader, and a grandchild stays in that group after it is
    /// reparented to launchd. The working directory: `setsid` (Python's
    /// `start_new_session`) leaves the group, but the child still stands in
    /// the run's own directory, `workspace`. The environment would be a
    /// better mark, and macOS hides it for its own binaries (`sleep`, `sh`).
    /// A script that detaches and changes directory escapes both; this is a
    /// run's cleanup, not a sandbox. Only this user's processes are stopped.
    static func stopLeftovers(group: pid_t, workspace: URL, since: Date) async {
        let leftovers = leftoverProcesses(group: group, workspace: workspace, since: since)
        guard !leftovers.isEmpty else { return }
        for pid in leftovers { kill(pid, SIGTERM) }
        let deadline = Date().addingTimeInterval(killGrace)
        while Date() < deadline, leftovers.contains(where: { kill($0, 0) == 0 }) {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        for pid in leftovers { kill(pid, SIGKILL) }
    }

    static func leftoverProcesses(group: pid_t, workspace: URL, since: Date) -> [pid_t] {
        let user = getuid(), own = getpid()
        let earliest = since.timeIntervalSince1970 - 1
        let directories = Set([workspace.path, realpath(workspace.path, nil).map { resolved in
            defer { free(resolved) }
            return String(cString: resolved)
        } ?? workspace.path])
        return processTable().compactMap { entry in
            let pid = entry.kp_proc.p_pid
            guard pid > 1, pid != own, entry.kp_eproc.e_ucred.cr_uid == user, entry.kp_proc.p_stat != SZOMB else { return nil }
            if entry.kp_eproc.e_pgid == group { return pid }
            let started = entry.kp_proc.p_un.__p_starttime
            guard Double(started.tv_sec) + Double(started.tv_usec) / 1_000_000 >= earliest, let cwd = workingDirectory(of: pid) else { return nil }
            return directories.contains { cwd == $0 || cwd.hasPrefix($0 + "/") } ? pid : nil
        }
    }

    private static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    }
}
