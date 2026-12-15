import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

@MainActor
final class TrackpadGestureManager: ObservableObject {
    @Published private(set) var isGlobalTapActive: Bool = false
    @Published private(set) var hasPermission: Bool = false

    var onPinchIn: (() -> Void)?
    var onPinchOut: (() -> Void)?

    private var isEnabled: Bool = true
    private var pinchMode: TrackpadPinchMode = .fourOrFiveFingers
    private var sensitivity: GestureSensitivity = .medium

    private nonisolated(unsafe) var eventTap: CFMachPort?
    private nonisolated(unsafe) var runLoopSource: CFRunLoopSource?
    private nonisolated(unsafe) var localMonitor: Any?
    private nonisolated(unsafe) var globalFallbackMonitor: Any?
    private var permissionRetryTimer: Timer?

    // Gesture tracking state
    private var trackedFingerCount: Int = 0
    private var baselineCentroid: CGPoint = .zero
    private var peakSpread: CGFloat = 0
    private var minSpread: CGFloat = 0
    private var gestureStartTime: TimeInterval = 0
    private var hasTriggeredInCurrentGesture: Bool = false
    private var lastTriggerTime: TimeInterval = 0
    private var lastProcessedTimestamp: TimeInterval = 0

    func configure(enabled: Bool, mode: TrackpadPinchMode, sensitivity: GestureSensitivity) {
        self.isEnabled = enabled
        self.pinchMode = mode
        self.sensitivity = sensitivity

        if enabled {
            startMonitoring()
        } else {
            stopMonitoring()
        }
    }

    func refreshPermissionStatus() {
        let trusted = AXIsProcessTrusted() || CGPreflightListenEventAccess()
        if hasPermission != trusted {
            hasPermission = trusted
        }
        if isEnabled && !isGlobalTapActive && trusted {
            startGlobalTap()
        }
    }

    func requestPermissionAndOpenSettings() {
        let promptKey = "AXTrustedCheckOptionPrompt"
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)

        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startPermissionRetryTimerIfNeeded()
    }

    func startMonitoring() {
        installLocalMonitorIfNeeded()
        hasPermission = AXIsProcessTrusted() || CGPreflightListenEventAccess()
        if !isGlobalTapActive {
            startGlobalTap()
        }
        if !isGlobalTapActive {
            installGlobalFallbackMonitorIfNeeded()
            startPermissionRetryTimerIfNeeded()
        }
    }

    func stopMonitoring() {
        permissionRetryTimer?.invalidate()
        permissionRetryTimer = nil

        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let globalFallbackMonitor {
            NSEvent.removeMonitor(globalFallbackMonitor)
            self.globalFallbackMonitor = nil
        }
        teardownEventTap()
        resetGestureState()
    }

    // MARK: - Event Tap & Monitors

    private func installLocalMonitorIfNeeded() {
        guard localMonitor == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .gesture) { [weak self] event in
            self?.processGestureEvent(event)
            return event
        }
    }

    private func installGlobalFallbackMonitorIfNeeded() {
        guard globalFallbackMonitor == nil, eventTap == nil else { return }
        globalFallbackMonitor = NSEvent.addGlobalMonitorForEvents(matching: .gesture) { [weak self] event in
            self?.processGestureEvent(event)
        }
    }

    private func startGlobalTap() {
        guard eventTap == nil else { return }

        // NSEvent.EventType.gesture rawValue is 29
        let gestureMask: CGEventMask = (1 << 29)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        let callback: CGEventTapCallBack = { _, type, cgEvent, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(cgEvent) }
            let manager = Unmanaged<TrackpadGestureManager>.fromOpaque(userInfo).takeUnretainedValue()

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = manager.eventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                return Unmanaged.passUnretained(cgEvent)
            }

            if let nsEvent = NSEvent(cgEvent: cgEvent), nsEvent.type == .gesture {
                MainActor.assumeIsolated {
                    manager.processGestureEvent(nsEvent)
                }
            }
            return Unmanaged.passUnretained(cgEvent)
        }

        // Try session tap first (Accessibility), then HID tap (Input Monitoring)
        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: gestureMask,
            callback: callback,
            userInfo: selfPtr
        ) ?? CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: gestureMask,
            callback: callback,
            userInfo: selfPtr
        )

        guard let tap else {
            isGlobalTapActive = false
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        self.isGlobalTapActive = true
        self.hasPermission = true

        // Remove fallback monitor if tap succeeded to avoid duplicate delivery
        if let globalFallbackMonitor {
            NSEvent.removeMonitor(globalFallbackMonitor)
            self.globalFallbackMonitor = nil
        }

        permissionRetryTimer?.invalidate()
        permissionRetryTimer = nil
    }

    private func teardownEventTap() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        isGlobalTapActive = false
    }

    private func startPermissionRetryTimerIfNeeded() {
        guard permissionRetryTimer == nil else { return }
        permissionRetryTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshPermissionStatus()
                if self.isGlobalTapActive || !self.isEnabled {
                    self.permissionRetryTimer?.invalidate()
                    self.permissionRetryTimer = nil
                }
            }
        }
    }

    // MARK: - 4/5-Finger Pinch Recognition

    private func processGestureEvent(_ event: NSEvent) {
        guard isEnabled else { return }

        // Deduplicate if both local monitor and session event tap deliver the same touch frame
        if event.timestamp == lastProcessedTimestamp {
            return
        }
        lastProcessedTimestamp = event.timestamp

        let touches = event.touches(matching: .touching, in: nil).filter { !$0.isResting }
        let count = touches.count

        // Reset when fewer than required fingers are touching
        if count < pinchMode.minFingers || count > max(pinchMode.maxFingers, 5) {
            if trackedFingerCount > 0 {
                resetGestureState()
            }
            return
        }

        // Ignore if finger count exceeds configured max (e.g., 4-only mode when 5 fingers touch)
        if count > pinchMode.maxFingers {
            resetGestureState()
            return
        }

        // Compute centroid and mean radial distance (spread) in normalized trackpad coordinates (0..1)
        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for t in touches {
            sumX += t.normalizedPosition.x
            sumY += t.normalizedPosition.y
        }
        let invN = 1.0 / CGFloat(count)
        let centroid = CGPoint(x: sumX * invN, y: sumY * invN)

        var totalDist: CGFloat = 0
        for t in touches {
            let dx = t.normalizedPosition.x - centroid.x
            let dy = t.normalizedPosition.y - centroid.y
            totalDist += hypot(dx, dy)
        }
        let spread = totalDist * invN

        let now = ProcessInfo.processInfo.systemUptime

        // Initialize or re-baseline when finger count settles upward (e.g., 4 -> 5 fingers landing)
        if trackedFingerCount == 0 || (count > trackedFingerCount && !hasTriggeredInCurrentGesture) {
            trackedFingerCount = count
            baselineCentroid = centroid
            peakSpread = spread
            minSpread = spread
            gestureStartTime = now
            return
        }

        // If already triggered in this touch sequence, wait until user lifts fingers
        if hasTriggeredInCurrentGesture {
            return
        }

        // Cooldown between consecutive triggers
        if now - lastTriggerTime < 0.45 {
            return
        }

        // Expire stale resting sequences (> 1.4s without pinching)
        if now - gestureStartTime > 1.4 {
            baselineCentroid = centroid
            peakSpread = spread
            minSpread = spread
            gestureStartTime = now
            return
        }

        // Update spread extremes
        if spread > peakSpread { peakSpread = spread }
        if spread < minSpread { minSpread = spread }

        // Guard against parallel 4-finger Space/Mission Control swipes (large centroid travel)
        let centroidTravel = hypot(centroid.x - baselineCentroid.x, centroid.y - baselineCentroid.y)
        if centroidTravel > 0.26 {
            return
        }

        let relThreshold = sensitivity.relativeThreshold
        let absThreshold = sensitivity.absoluteThreshold

        // Detect Pinch-In (fingers closing together -> Show Launchpad)
        let shrinkAbs = peakSpread - spread
        let shrinkRel = peakSpread > 0.02 ? (shrinkAbs / peakSpread) : 0
        if shrinkRel >= relThreshold && shrinkAbs >= absThreshold {
            hasTriggeredInCurrentGesture = true
            lastTriggerTime = now
            onPinchIn?()
            return
        }

        // Detect Pinch-Out (fingers spreading apart -> Hide Launchpad)
        let expandAbs = spread - minSpread
        let expandRel = minSpread > 0.02 ? (expandAbs / minSpread) : 0
        if expandRel >= (relThreshold + 0.04) && expandAbs >= absThreshold {
            hasTriggeredInCurrentGesture = true
            lastTriggerTime = now
            onPinchOut?()
            return
        }
    }

    private func resetGestureState() {
        trackedFingerCount = 0
        peakSpread = 0
        minSpread = 0
        hasTriggeredInCurrentGesture = false
    }

    deinit {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        if let globalFallbackMonitor {
            NSEvent.removeMonitor(globalFallbackMonitor)
        }
    }
}
