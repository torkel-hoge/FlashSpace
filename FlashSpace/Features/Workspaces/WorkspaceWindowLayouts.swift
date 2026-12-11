import AppKit
import Combine
import CryptoKit

final class WorkspaceWindowLayouts {
    private struct WindowMatches {
        var unique: [String: AXUIElement] = [:]
        var ambiguous: Set<String> = []

        mutating func add(_ window: AXUIElement, for key: String) {
            guard !ambiguous.contains(key) else { return }
            if unique.updateValue(window, forKey: key) != nil {
                unique.removeValue(forKey: key)
                ambiguous.insert(key)
            }
        }
    }

    private typealias FramesByDisplay = WorkspaceWindowLayoutFile.FramesByDisplay

    private let repository: WorkspaceRepository
    private let profiles: ProfilesRepository
    private let settings: WorkspaceSettings
    private var cancellables = Set<AnyCancellable>()
    private var settleTask: DispatchWorkItem?
    private var file = WorkspaceWindowLayoutFile()
    private var lastWritten: WorkspaceWindowLayoutFile?
    private var connectedDisplays: Set<String> = []
    private var pendingFrames: FramesByDisplay = [:]

    private var layouts: WorkspaceWindowLayoutFile.Layouts {
        get { file.profiles[profiles.selectedProfile.id, default: .init()] }
        set { file.profiles[profiles.selectedProfile.id] = newValue }
    }

    init(repository: WorkspaceRepository, profiles: ProfilesRepository, settings: WorkspaceSettings) {
        self.repository = repository
        self.profiles = profiles
        self.settings = settings

        do {
            file = try WorkspaceWindowLayoutFile.load(from: WorkspaceWindowLayoutFile.url)
            lastWritten = file
        } catch {
            Logger.log(error)
        }

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.displaysChanged() }
            .store(in: &cancellables)

        Timer.publish(every: 2, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.sampleDisplays() }
            .store(in: &cancellables)

        settings.$restoreWindowsOnDisplayReconnect
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in self?.setReconnectEnabled(enabled) }
            .store(in: &cancellables)
    }

    func reset() {
        setReconnectEnabled(settings.restoreWindowsOnDisplayReconnect, restoreConnected: false)
    }

    func finishMove(
        _ windows: [(window: AXUIElement, frame: CGRect)],
        from source: NSScreen,
        to target: NSScreen
    ) {
        let targetBounds = target.normalizedVisibleFrame
        let sourceID = source.layoutDisplayID
        let targetID = target.layoutDisplayID
        let sourceBounds = source.normalizedVisibleFrame
        let matches = matchOpenWindows()
        let keyByWindow = Dictionary(uniqueKeysWithValues: matches.unique.map { ($0.value, $0.key) })
        var updated = layouts

        for entry in windows {
            let key = keyByWindow[entry.window]
            if let key {
                // A manual move supersedes any automatic restore still waiting for this window.
                removeReconnectFrame(for: key, from: &pendingFrames)
                removeReconnectFrame(for: key, from: &updated.reconnect)
            }

            if settings.restoreWindowsOnWorkspaceMove {
                guard let key else { continue }
                if let sourceID {
                    updated.beforeMove[sourceID, default: [:]][key] = localFrame(entry.frame, in: sourceBounds)
                }
                if let targetID, let frame = updated.beforeMove[targetID]?[key] {
                    entry.window.restoreFrame(fittedFrame(frame, in: targetBounds), in: targetBounds)
                    continue
                }
            }

            if settings.maximizeWindowsOnWorkspaceMove {
                entry.window.restoreFrame(targetBounds, in: targetBounds)
            }
        }

        for key in matches.ambiguous {
            removeReconnectFrame(for: key, from: &updated.beforeMove)
        }
        layouts = updated
        saveIfChanged()
        sampleDisplays()
    }

    private func setReconnectEnabled(_ enabled: Bool, restoreConnected: Bool = true) {
        settleTask?.cancel()
        settleTask = nil
        connectedDisplays = Set(externalScreens().keys)
        pendingFrames = enabled ? layouts.reconnect : [:]
        if !restoreConnected {
            pendingFrames = pendingFrames.filter { !connectedDisplays.contains($0.key) }
        }
        if enabled { displaysChanged() }
    }

    private func displaysChanged() {
        guard settings.restoreWindowsOnDisplayReconnect else { return }
        syncConnectedDisplays(Set(externalScreens().keys))
        scheduleRestore(attempts: 4)
    }

    private func scheduleRestore(attempts: Int) {
        settleTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.restoreReconnectedDisplays(attempts: attempts) }
        settleTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(1200), execute: task)
    }

    private func restoreReconnectedDisplays(attempts: Int) {
        settleTask = nil
        guard settings.restoreWindowsOnDisplayReconnect, !settings.isPaused, AXIsProcessTrusted() else { return }
        let screens = externalScreens()
        syncConnectedDisplays(Set(screens.keys))
        let ready = connectedDisplays.intersection(pendingFrames.keys)
        if !ready.isEmpty {
            let matches = matchOpenWindows()
            for id in ready {
                guard let screen = screens[id], let saved = pendingFrames[id] else { continue }
                let remaining = restore(saved, on: screen, using: matches)
                pendingFrames[id] = attempts > 1 && !remaining.isEmpty ? remaining : nil
            }
        }
        if connectedDisplays.isDisjoint(with: pendingFrames.keys) {
            sampleDisplays()
        } else {
            scheduleRestore(attempts: attempts - 1)
        }
    }

    private func restore(
        _ saved: [String: CGRect],
        on screen: NSScreen,
        using matches: WindowMatches
    ) -> [String: CGRect] {
        let bounds = screen.normalizedVisibleFrame
        return saved.filter { key, frame in
            if matches.ambiguous.contains(key) { return false }
            guard let window = matches.unique[key] else { return true }
            guard window.canRestoreLayout else { return false }
            return !window.restoreFrame(fittedFrame(frame, in: bounds), in: bounds)
        }
    }

    private func sampleDisplays() {
        guard settings.restoreWindowsOnDisplayReconnect, !settings.isPaused,
              settleTask == nil, AXIsProcessTrusted() else { return }

        let screens = externalScreens()
        syncConnectedDisplays(Set(screens.keys))
        guard !screens.isEmpty else { return }
        guard connectedDisplays.isDisjoint(with: pendingFrames.keys) else {
            scheduleRestore(attempts: 4)
            return
        }

        let reserved = Set(pendingFrames.values.flatMap(\.keys))
        let matches = matchOpenWindows()
        let displays = screens.map { (id: $0.key, frame: $0.value.normalizedFrame, bounds: $0.value.normalizedVisibleFrame) }
        var snapshots = layouts.reconnect.filter { !connectedDisplays.contains($0.key) }
        for (key, window) in matches.unique where !reserved.contains(key) {
            guard window.canRestoreLayout, let frame = window.frame else { continue }
            let center = CGPoint(x: frame.midX, y: frame.midY)
            guard let display = displays.first(where: { $0.frame.contains(center) }) else { continue }
            snapshots[display.id, default: [:]][key] = localFrame(frame, in: display.bounds)
        }
        layouts.reconnect = snapshots
        saveIfChanged()
    }

    private func syncConnectedDisplays(_ current: Set<String>) {
        for id in connectedDisplays.subtracting(current) where pendingFrames[id] == nil {
            pendingFrames[id] = layouts.reconnect[id]
        }
        connectedDisplays = current
    }

    private func removeReconnectFrame(for key: String, from frames: inout FramesByDisplay) {
        for id in Array(frames.keys) {
            frames[id]?.removeValue(forKey: key)
            if frames[id]?.isEmpty == true { frames.removeValue(forKey: id) }
        }
    }

    private func saveIfChanged() {
        guard let lastWritten, file != lastWritten else { return }
        do {
            try file.save(to: WorkspaceWindowLayoutFile.url)
            self.lastWritten = file
        } catch {
            Logger.log(error)
        }
    }

    private func matchOpenWindows() -> WindowMatches {
        let apps = repository.workspaces.flatMap(\.apps)
        var matches = WindowMatches()
        for app in NSWorkspace.shared.runningRegularApps where apps.containsApp(app) {
            guard let bundleID = app.bundleIdentifier else { continue }
            for window in app.windowElements where window.subrole == "AXStandardWindow" {
                guard let key = windowKey(window, bundleID: bundleID) else { continue }
                matches.add(window, for: key)
            }
        }
        return matches
    }

    private func windowKey(_ window: AXUIElement, bundleID: String) -> String? {
        let components: [String]
        if let document = window.document, !document.isEmpty {
            components = [bundleID, "document", document]
        } else if let title = window.title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            components = [bundleID, "title", title]
        } else {
            return nil
        }
        let bytes = Data(components.joined(separator: "\u{0}").utf8)
        return Data(SHA256.hash(data: bytes)).base64EncodedString()
    }

    private func externalScreens() -> [String: NSScreen] {
        var screens: [String: NSScreen] = [:]
        for screen in NSScreen.screens where screen.isExternal {
            if let id = screen.layoutDisplayID {
                screens[id] = screen
            }
        }
        return screens
    }

    private func localFrame(_ frame: CGRect, in bounds: CGRect) -> CGRect {
        frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
    }

    private func fittedFrame(_ local: CGRect, in bounds: CGRect) -> CGRect {
        let width = min(local.width, bounds.width)
        let height = min(local.height, bounds.height)
        return CGRect(
            x: bounds.minX + min(max(0, local.minX), bounds.width - width),
            y: bounds.minY + min(max(0, local.minY), bounds.height - height),
            width: width,
            height: height
        )
    }
}
