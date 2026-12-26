import CoreServices
import Foundation

/// Lightweight recursive directory watcher powered by macOS CoreServices FSEvents.
public final class DirectoryWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.agenttokenhud.fsevents", qos: .utility)
    private let debounceQueue = DispatchQueue(label: "com.agenttokenhud.fsevents.debounce", qos: .utility)
    private var streamRef: FSEventStreamRef?
    private var pendingWorkItem: DispatchWorkItem?
    private let onChange: @Sendable () -> Void
    private let debounceInterval: TimeInterval

    public init(paths: [String], debounceInterval: TimeInterval = 0.4, onChange: @escaping @Sendable () -> Void) {
        self.debounceInterval = debounceInterval
        self.onChange = onChange
        start(paths: paths)
    }

    deinit {
        stop()
    }

    private func start(paths: [String]) {
        let existingPaths = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existingPaths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer
        )

        let callback: FSEventStreamCallback = { _, clientCallBackInfo, _, _, _, _ in
            guard let info = clientCallBackInfo else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            watcher.scheduleNotify()
        }

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            existingPaths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.3,
            flags
        ) else {
            return
        }

        self.streamRef = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    private func scheduleNotify() {
        debounceQueue.async { [weak self] in
            guard let self else { return }
            self.pendingWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.onChange()
            }
            self.pendingWorkItem = item
            self.debounceQueue.asyncAfter(deadline: .now() + self.debounceInterval, execute: item)
        }
    }

    public func stop() {
        debounceQueue.sync {
            pendingWorkItem?.cancel()
            pendingWorkItem = nil
        }
        guard let stream = streamRef else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        streamRef = nil
    }
}
