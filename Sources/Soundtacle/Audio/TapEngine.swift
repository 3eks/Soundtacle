import CoreAudio
import Foundation
import os

/// Owns one `AppTap` per app that needs one and keeps them healthy.
///
/// Starting a tap takes tens of milliseconds, so the work runs on a private
/// queue. Plans that arrive meanwhile replace each other.
final class TapEngine {
    struct Request: Equatable {
        var processObjectIDs: [AudioObjectID]
        /// Only measures the level.
        var listensOnly = false
        var gain: Float
        var eqEnabled: Bool
        var eqGains: [Double]
        var balance: Double
        var outputDeviceUIDs: [String]
        /// Sample rates of those devices. A change rebuilds the tap.
        var outputSampleRates: [Double] = []
        var isPlaying = true

        /// Changes that need a new tap.
        func needsRebuild(from old: Request) -> Bool {
            listensOnly != old.listensOnly || outputDeviceUIDs != old.outputDeviceUIDs || outputSampleRates != old.outputSampleRates
        }
    }

    struct Plan: Equatable {
        var requests: [String: Request] = [:]
    }

    private struct Entry {
        var tap: AppTap
        var request: Request
        var watchdog = TapWatchdog()
        /// Seconds the tap has been running without sound.
        var silentFor = 0.0
    }

    typealias Completion = @MainActor ([String: String]) -> Void

    private struct Inbox {
        var plan: Plan?
        var completion: Completion?
    }

    private static let watchdogInterval = 1.0
    /// Wait before a failed tap is tried again.
    private static let retryDelay = 3.0
    /// Longest wait for a new tap to start. AirPlay and Bluetooth are slow.
    private static let handoverLimit = 1.0

    /// Seconds of silence before a tap pauses.
    private let lingerTime: Double
    private let queue = DispatchQueue(label: "app.soundtacle.engine", qos: .userInitiated)
    private let inbox = OSAllocatedUnfairLock(uncheckedState: Inbox())
    private let meters = OSAllocatedUnfairLock(uncheckedState: [String: (meter: SignalMeter, listensOnly: Bool)]())

    // Only touched on `queue`.
    private var entries: [String: Entry] = [:]
    private var failures: [String: (request: Request, message: String, date: Date)] = [:]
    private var plan = Plan()
    private var timer: DispatchSourceTimer?

    init(lingerTime: Double = 5) {
        self.lingerTime = lingerTime
    }

    // MARK: - Requests

    /// Makes the running taps match `plan` in the background. `completion`
    /// receives errors by app key.
    func apply(_ plan: Plan, completion: Completion? = nil) {
        let isScheduled = inbox.withLockUnchecked { inbox in
            let waiting = inbox.plan != nil
            inbox.plan = plan
            inbox.completion = completion
            return waiting
        }
        guard !isScheduled else { return }
        queue.async { [weak self] in self?.drainInbox() }
    }

    /// Blocks until every tap has stopped.
    func stopAll() {
        inbox.withLockUnchecked { $0 = Inbox() }
        queue.sync {
            plan = Plan()
            entries.values.forEach { $0.tap.stop() }
            entries.removeAll()
            failures.removeAll()
            publishMeters()
            updateTimer()
        }
    }

    /// Drops every tap after coreaudiod was restarted.
    func forgetAll() {
        queue.async { [weak self] in
            guard let self else { return }
            entries.values.forEach { $0.tap.abandon() }
            entries.removeAll()
            failures.removeAll()
            plan = Plan()
            publishMeters()
            updateTimer()
        }
    }

    /// Level of an app (0...1), or `nil` without a tap.
    func level(of key: String) -> Float? {
        meters.withLockUnchecked { $0[key] }.map { $0.listensOnly ? $0.meter.inputLevel : $0.meter.outputLevel }
    }

    // MARK: - Applying (on `queue`)

    private func drainInbox() {
        let next = inbox.withLockUnchecked { inbox in
            defer { inbox = Inbox() }
            return inbox
        }
        guard let newPlan = next.plan else { return }
        plan = newPlan
        let errors = reconcile()
        if let completion = next.completion {
            Task { @MainActor in completion(errors) }
        }
    }

    private func reconcile() -> [String: String] {
        for key in Array(entries.keys) where plan.requests[key] == nil {
            entries.removeValue(forKey: key)?.tap.stop()
        }
        failures = failures.filter { plan.requests[$0.key] != nil }

        for (key, request) in plan.requests where !update(key, to: request) {
            replace(key, with: request)
        }
        publishMeters()
        updateTimer()
        return failures.mapValues(\.message)
    }

    /// Adjusts a running tap in place. Returns false when a new one is needed.
    private func update(_ key: String, to request: Request) -> Bool {
        guard var entry = entries[key] else { return false }
        let old = entry.request
        let processesChanged = old.processObjectIDs != request.processObjectIDs
        if request.needsRebuild(from: old)
            || (processesChanged && !entry.tap.updateProcesses(request.processObjectIDs)) {
            return false
        }
        if request.isPlaying {
            entry.silentFor = 0
            guard (try? entry.tap.setRunning(true)) != nil else { return false }
        }
        if !request.listensOnly, old.gain != request.gain { entry.tap.setGain(request.gain) }
        if old.balance != request.balance { entry.tap.setBalance(request.balance) }
        if old.eqEnabled != request.eqEnabled || old.eqGains != request.eqGains {
            entry.tap.setEQ(enabled: request.eqEnabled, gains: request.eqGains)
        }
        entry.request = request
        entries[key] = entry
        return true
    }

    /// The old tap keeps playing until the new one runs.
    private func replace(_ key: String, with request: Request) {
        let old = entries.removeValue(forKey: key)?.tap
        start(key, request)
        guard let old else { return }
        if request.isPlaying, let new = entries[key]?.tap {
            let deadline = Date().addingTimeInterval(Self.handoverLimit)
            while new.meter.heartbeat == 0, Date() < deadline { usleep(2_000) }
            old.setGain(0)
            usleep(50_000)
        }
        old.stop()
    }

    private func start(_ key: String, _ request: Request) {
        if let failure = failures[key],
           !request.needsRebuild(from: failure.request),
           failure.request.processObjectIDs == request.processObjectIDs,
           Date().timeIntervalSince(failure.date) < Self.retryDelay {
            return
        }
        do {
            let tap = try AppTap(
                appKey: key,
                processObjectIDs: request.processObjectIDs,
                controlQueue: queue,
                listensOnly: request.listensOnly,
                outputDeviceUIDs: request.outputDeviceUIDs,
                startsRunning: request.isPlaying,
                initialGain: request.listensOnly ? 0 : request.gain,
                eqEnabled: request.eqEnabled,
                eqGains: request.eqGains,
                balance: request.balance
            )
            tap.onWake = { [weak self] in self?.updateTimer() }
            entries[key] = Entry(tap: tap, request: request)
            failures.removeValue(forKey: key)
        } catch {
            failures[key] = (request, "\(error)", Date())
        }
    }

    private func publishMeters() {
        let current = entries.mapValues { (meter: $0.tap.meter, listensOnly: $0.request.listensOnly) }
        meters.withLockUnchecked { $0 = current }
    }

    // MARK: - Watchdog (on `queue`)

    private func updateTimer() {
        let isNeeded = entries.values.contains(where: \.tap.isRunning)
        guard isNeeded != (timer != nil) else { return }
        timer?.cancel()
        timer = nil
        guard isNeeded else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + Self.watchdogInterval, repeating: Self.watchdogInterval, leeway: .milliseconds(200))
        source.setEventHandler { [weak self] in self?.checkHealth(elapsed: Self.watchdogInterval) }
        source.resume()
        timer = source
    }

    private func checkHealth(elapsed: Double) {
        var restarted = false
        for key in Array(entries.keys) {
            guard var entry = entries[key], entry.tap.isRunning else { continue }
            if !entry.request.isPlaying {
                entry.silentFor += elapsed
                // The plan can be outdated, because taps wake up on their own.
                if entry.silentFor >= lingerTime, !entry.tap.isAppPlaying {
                    try? entry.tap.setRunning(false)
                    entry.silentFor = 0
                }
            }
            let isDead = entry.watchdog.check(
                heartbeat: entry.tap.meter.heartbeat,
                isPlaying: entry.request.isPlaying,
                elapsed: elapsed
            )
            entries[key] = entry
            guard isDead else { continue }
            entry.tap.stop()
            entries.removeValue(forKey: key)
            start(key, entry.request)
            entry.watchdog.tapRestarted()
            entries[key]?.watchdog = entry.watchdog
            restarted = true
        }
        if restarted { publishMeters() }
        updateTimer()
    }
}
