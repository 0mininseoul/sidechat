import Foundation
import Darwin

// Two hosts would scroll one chat list and close each other's rooms, so only the one holding this lock touches KakaoTalk.
// The lock belongs to the process and ends with it; the file holds nothing.
final class HostLock {
    private let path: String
    private var descriptor: Int32 = -1
    private(set) var held = false

    init(path: String) { self.path = path }

    func acquire() -> Bool {
        if held { return true }
        if descriptor < 0 {
            let folder = (path as NSString).deletingLastPathComponent
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        }
        held = descriptor >= 0 && flock(descriptor, LOCK_EX | LOCK_NB) == 0
        return held
    }
}

// Usage numbers live next to the lock (spec 7.10).
func usageFolder() -> String {
    #if SIDECHAT_SYNTHETIC
    return ProcessInfo.processInfo.environment["SIDECHAT_TEST_USAGE_DIR"] ?? NSTemporaryDirectory() + "sidechat-test-\(getpid())"
    #else
    return sidechatSupportFolder(home: NSHomeDirectory())
    #endif
}

func hostLockPath() -> String {
    #if SIDECHAT_SYNTHETIC
    return ProcessInfo.processInfo.environment["SIDECHAT_TEST_LOCK"] ?? NSTemporaryDirectory() + "sidechat-test-\(getpid())/host.lock"
    #else
    return NSHomeDirectory() + "/Library/Application Support/Sidechat/host.lock"
    #endif
}
