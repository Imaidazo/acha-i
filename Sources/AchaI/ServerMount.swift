import Foundation
import NetFS

/// Mounts a network share (smb://, afp://, nfs://…) without going through Finder. macOS shows
/// its own window when a name and password are needed.
@MainActor
enum ServerMount {
    static func mount(_ url: URL, done: @escaping @MainActor (URL?, String?) -> Void) {
        let openOptions = NSMutableDictionary()
        openOptions[kNAUIOptionKey] = kNAUIOptionAllowUI
        var request: AsyncRequestID?
        let status = NetFSMountURLAsync(url as CFURL, nil, nil, nil, openOptions, nil, &request, .main) { status, _, mountPoints in
            let first = (mountPoints as? [String])?.first.map { URL(fileURLWithPath: $0) }
            let failure = status == 0 ? nil : String(cString: strerror(status))
            MainActor.assumeIsolated { done(first, failure) }
        }
        if status != 0 { done(nil, String(cString: strerror(status))) }
    }
}
