import CoreFoundation
import Darwin
import Foundation

struct IOReportPowerReading: Equatable {
    let cpuWatts: Double?
    let gpuWatts: Double?
    let aneWatts: Double?
    let memoryWatts: Double?
    let gpuMemoryWatts: Double?
    let displayWatts: Double?
    let externalDisplayWatts: Double?
    let sampledAt: Date
    let measurementWindow: TimeInterval

    var cpuPower: ElectricalObservation? { observation(cpuWatts) }
    var gpuPower: ElectricalObservation? { observation(gpuWatts) }
    var anePower: ElectricalObservation? { observation(aneWatts) }
    var memoryPower: ElectricalObservation? { observation(memoryWatts) }
    var gpuMemoryPower: ElectricalObservation? { observation(gpuMemoryWatts) }
    var displayPower: ElectricalObservation? { observation(displayWatts) }
    var externalDisplayPower: ElectricalObservation? { observation(externalDisplayWatts) }

    init(
        cpuWatts: Double?,
        gpuWatts: Double?,
        aneWatts: Double?,
        memoryWatts: Double?,
        gpuMemoryWatts: Double?,
        displayWatts: Double?,
        externalDisplayWatts: Double?,
        sampledAt: Date,
        measurementWindow: TimeInterval
    ) {
        self.cpuWatts = cpuWatts
        self.gpuWatts = gpuWatts
        self.aneWatts = aneWatts
        self.memoryWatts = memoryWatts
        self.gpuMemoryWatts = gpuMemoryWatts
        self.displayWatts = displayWatts
        self.externalDisplayWatts = externalDisplayWatts
        self.sampledAt = sampledAt
        self.measurementWindow = measurementWindow
    }

    private func observation(_ watts: Double?) -> ElectricalObservation? {
        watts.map {
            ElectricalObservation(
                value: $0,
                unit: .watts,
                kind: .estimated,
                domain: .component,
                direction: nil,
                source: .ioReport,
                sampledAt: sampledAt,
                measurementWindow: measurementWindow,
                freshnessLimit: PowerObservationFreshness.live,
                stability: .privateABI,
                accessTier: .enhanced,
                confidence: .medium
            )
        }
    }
}

struct IOReportEnergySample {
    let channel: String
    let unit: String
    let energy: Int64
}

enum IOReportPowerDecoder {
    static func reading(
        from samples: [IOReportEnergySample],
        duration: TimeInterval,
        sampledAt: Date = Date(),
        suppressAllZeroPMGR: Bool = true
    ) -> IOReportPowerReading? {
        guard duration.isFinite, IOReportSampling.validWindow.contains(duration) else { return nil }

        var cpuAggregateWatts: [Int?: Double] = [:]
        var gpuWatts: Double?
        var aneWatts: Double?
        var memoryWatts: Double?
        var gpuMemoryWatts: Double?
        var displayWatts: Double?
        var externalDisplayWatts: Double?

        for sample in samples {
            guard let watts = watts(for: sample, duration: duration) else { continue }
            let scope = dieScope(for: sample.channel)
            let channel = baseChannelName(sample.channel)

            switch channel {
            case "CPU Energy":
                cpuAggregateWatts[scope] = max(cpuAggregateWatts[scope] ?? 0, watts)
            case "GPU Energy":
                add(watts, to: &gpuWatts)
            case let channel where channel.hasPrefix("ANE"):
                add(watts, to: &aneWatts)
            case let channel where channel.hasPrefix("DRAM"):
                add(watts, to: &memoryWatts)
            case let channel where channel.hasPrefix("GPU SRAM"):
                add(watts, to: &gpuMemoryWatts)
            case let channel where channel.hasPrefix("DISPEXT"):
                add(watts, to: &externalDisplayWatts)
            case let channel where channel.hasPrefix("DISP"):
                add(watts, to: &displayWatts)
            default:
                continue
            }
        }

        var cpuWatts = cpuPower(from: cpuAggregateWatts)

        if suppressAllZeroPMGR, isAllZeroPMGR(
            cpuWatts: cpuWatts,
            aneWatts: aneWatts,
            memoryWatts: memoryWatts,
            gpuMemoryWatts: gpuMemoryWatts,
            displayWatts: displayWatts,
            externalDisplayWatts: externalDisplayWatts
        ) {
            // An active Mac cannot consume zero CPU energy over a valid sampling window;
            // all-zero PMGR counters indicate entitlement-gated Energy Model channels.
            cpuWatts = nil
            aneWatts = nil
            memoryWatts = nil
            gpuMemoryWatts = nil
            displayWatts = nil
            externalDisplayWatts = nil
        }

        let values = [
            cpuWatts,
            gpuWatts,
            aneWatts,
            memoryWatts,
            gpuMemoryWatts,
            displayWatts,
            externalDisplayWatts
        ]
        guard values.contains(where: { $0 != nil }) else { return nil }

        return IOReportPowerReading(
            cpuWatts: cpuWatts,
            gpuWatts: gpuWatts,
            aneWatts: aneWatts,
            memoryWatts: memoryWatts,
            gpuMemoryWatts: gpuMemoryWatts,
            displayWatts: displayWatts,
            externalDisplayWatts: externalDisplayWatts,
            sampledAt: sampledAt,
            measurementWindow: duration
        )
    }

    static func hasPositivePMGR(in reading: IOReportPowerReading) -> Bool {
        [
            reading.cpuWatts,
            reading.aneWatts,
            reading.memoryWatts,
            reading.gpuMemoryWatts,
            reading.displayWatts,
            reading.externalDisplayWatts
        ].compactMap { $0 }.contains { $0 > 0 }
    }

    static func isAllZeroPMGR(in reading: IOReportPowerReading) -> Bool {
        isAllZeroPMGR(
            cpuWatts: reading.cpuWatts,
            aneWatts: reading.aneWatts,
            memoryWatts: reading.memoryWatts,
            gpuMemoryWatts: reading.gpuMemoryWatts,
            displayWatts: reading.displayWatts,
            externalDisplayWatts: reading.externalDisplayWatts
        )
    }

    private static func isAllZeroPMGR(
        cpuWatts: Double?,
        aneWatts: Double?,
        memoryWatts: Double?,
        gpuMemoryWatts: Double?,
        displayWatts: Double?,
        externalDisplayWatts: Double?
    ) -> Bool {
        let pmgrValues = [
            cpuWatts,
            aneWatts,
            memoryWatts,
            gpuMemoryWatts,
            displayWatts,
            externalDisplayWatts
        ]
        return cpuWatts == 0 && pmgrValues.compactMap { $0 }.allSatisfy { $0 == 0 }
    }

    private static func cpuPower(from values: [Int?: Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let dieValues = values.compactMap { scope, value in scope.map { ($0, value) } }
        if dieValues.contains(where: { $0.0 == IOReportChannelScope.firstDieIndex }) {
            return dieValues.reduce(0) { $0 + $1.1 }
        }
        return (values[nil] ?? 0) + dieValues.reduce(0) { $0 + $1.1 }
    }

    fileprivate static func baseChannelName(_ channel: String) -> String {
        guard channel.hasPrefix(IOReportChannelScope.diePrefix) else { return channel }
        let remainder = channel.dropFirst(IOReportChannelScope.diePrefix.count)
        guard let separator = remainder.firstIndex(of: "_") else { return channel }
        return String(remainder[remainder.index(after: separator)...])
    }

    private static func dieScope(for channel: String) -> Int? {
        guard channel.hasPrefix(IOReportChannelScope.diePrefix) else { return nil }
        let remainder = channel.dropFirst(IOReportChannelScope.diePrefix.count)
        guard let separator = remainder.firstIndex(of: "_") else { return nil }
        return Int(remainder[..<separator])
    }

    private static func watts(
        for sample: IOReportEnergySample,
        duration: TimeInterval
    ) -> Double? {
        guard sample.energy >= 0 else { return nil }

        let joules: Double
        switch sample.unit.lowercased() {
        case "j":
            joules = Double(sample.energy)
        case "mj":
            joules = Double(sample.energy) / IOReportEnergyScale.millijoulesPerJoule
        case "uj", "µj":
            joules = Double(sample.energy) / IOReportEnergyScale.microjoulesPerJoule
        case "nj":
            joules = Double(sample.energy) / IOReportEnergyScale.nanojoulesPerJoule
        default:
            return nil
        }
        return joules / duration
    }

    private static func add(_ value: Double, to total: inout Double?) {
        total = (total ?? 0) + value
    }
}

struct IOReportPowerTracker {
    struct Evaluation: Equatable {
        let reading: IOReportPowerReading?
        let shouldAdvanceBaseline: Bool
    }

    private(set) var hasObservedLivePMGR = false
    private var lastReading: IOReportPowerReading?
    private var lastReadingUptime: TimeInterval?

    func shouldSample(lastAttemptTimestamp: TimeInterval?, at uptime: TimeInterval) -> Bool {
        guard let lastAttemptTimestamp else { return true }
        let elapsed = uptime - lastAttemptTimestamp
        return elapsed < 0 || elapsed >= IOReportSampling.minimumRefreshInterval
    }

    func cachedReading(at uptime: TimeInterval) -> IOReportPowerReading? {
        guard let lastReading, let lastReadingUptime else { return nil }
        let age = uptime - lastReadingUptime
        guard age >= 0, age <= PowerObservationFreshness.live else { return nil }
        return lastReading
    }

    mutating func evaluate(
        samples: [IOReportEnergySample],
        duration: TimeInterval,
        at uptime: TimeInterval,
        sampledAt: Date = Date()
    ) -> Evaluation {
        guard duration.isFinite, IOReportSampling.validWindow.contains(duration) else {
            if cachedReading(at: uptime) == nil {
                lastReading = nil
                lastReadingUptime = nil
            }
            let resetBaseline = !duration.isFinite
                || duration <= 0
                || duration > IOReportSampling.validWindow.upperBound
            return Evaluation(
                reading: cachedReading(at: uptime),
                shouldAdvanceBaseline: resetBaseline
            )
        }

        guard let rawReading = IOReportPowerDecoder.reading(
            from: samples,
            duration: duration,
            sampledAt: sampledAt,
            suppressAllZeroPMGR: false
        ) else {
            return Evaluation(
                reading: cachedReading(at: uptime),
                shouldAdvanceBaseline: true
            )
        }

        if IOReportPowerDecoder.hasPositivePMGR(in: rawReading) {
            hasObservedLivePMGR = true
            lastReading = rawReading
            lastReadingUptime = uptime
            return Evaluation(reading: rawReading, shouldAdvanceBaseline: true)
        }

        if IOReportPowerDecoder.isAllZeroPMGR(in: rawReading) {
            if hasObservedLivePMGR {
                if duration < IOReportSampling.maximumZeroPMGRHoldover,
                   let cached = cachedReading(at: uptime) {
                    return Evaluation(reading: cached, shouldAdvanceBaseline: false)
                }
                lastReading = rawReading
                lastReadingUptime = uptime
                return Evaluation(reading: rawReading, shouldAdvanceBaseline: true)
            }

            let suppressed = IOReportPowerDecoder.reading(
                from: samples,
                duration: duration,
                sampledAt: sampledAt,
                suppressAllZeroPMGR: true
            )
            if let suppressed {
                lastReading = suppressed
                lastReadingUptime = uptime
            }
            return Evaluation(
                reading: suppressed ?? cachedReading(at: uptime),
                shouldAdvanceBaseline: true
            )
        }

        lastReading = rawReading
        lastReadingUptime = uptime
        return Evaluation(reading: rawReading, shouldAdvanceBaseline: true)
    }
}

final class IOReportPowerReader {
    private let api: IOReportAPI
    private let channels: CFMutableDictionary
    private let subscription: UnsafeMutableRawPointer
    private let retainedSubscribedChannels: CFMutableDictionary?
    private var previousSample: CFDictionary?
    private var previousTimestamp: TimeInterval?
    private var lastAttemptTimestamp: TimeInterval?
    private var tracker = IOReportPowerTracker()

    init?() {
        guard let api = IOReportAPI(),
              let channels = api.makePowerChannels() else {
            return nil
        }

        var subscribedChannels: Unmanaged<CFMutableDictionary>?
        guard let subscription = api.createSubscription(
            nil,
            channels,
            &subscribedChannels,
            IOReportAPIOption.default,
            nil
        ) else {
            return nil
        }

        let retainedChannels = subscribedChannels?.takeRetainedValue()
        self.api = api
        self.channels = channels
        self.subscription = subscription
        self.retainedSubscribedChannels = retainedChannels

        let sampleChannels = retainedChannels ?? channels
        if let initialSample = api.createSamples(subscription, sampleChannels, nil)?.takeRetainedValue() {
            let now = ProcessInfo.processInfo.systemUptime
            self.previousSample = initialSample
            self.previousTimestamp = now
            self.lastAttemptTimestamp = now
        }
    }

    deinit {
        Unmanaged<AnyObject>.fromOpaque(subscription).release()
    }

    func read(at date: Date = Date()) -> IOReportPowerReading? {
        let timestamp = ProcessInfo.processInfo.systemUptime
        if !tracker.shouldSample(lastAttemptTimestamp: lastAttemptTimestamp, at: timestamp) {
            return tracker.cachedReading(at: timestamp)
        }
        lastAttemptTimestamp = timestamp

        let sampleChannels = retainedSubscribedChannels ?? channels
        guard let sample = api.createSamples(subscription, sampleChannels, nil)?.takeRetainedValue() else {
            previousSample = nil
            previousTimestamp = nil
            return tracker.cachedReading(at: timestamp)
        }

        guard let previousSample,
              let previousTimestamp,
              timestamp > previousTimestamp,
              let delta = api.createSamplesDelta(previousSample, sample, nil)?.takeRetainedValue()
        else {
            self.previousSample = sample
            self.previousTimestamp = timestamp
            return tracker.cachedReading(at: timestamp)
        }

        let samples = api.energySamples(in: delta)
        let evaluation = tracker.evaluate(
            samples: samples,
            duration: timestamp - previousTimestamp,
            at: timestamp,
            sampledAt: date
        )
        if evaluation.shouldAdvanceBaseline {
            self.previousSample = sample
            self.previousTimestamp = timestamp
        }
        return evaluation.reading
    }
}

private final class IOReportAPI {
    typealias CopyAllChannels = @convention(c) (UInt64, UInt64) -> Unmanaged<CFDictionary>?
    typealias CopyChannelsInGroup = @convention(c) (
        CFString?,
        CFString?,
        UInt64,
        UInt64,
        UInt64
    ) -> Unmanaged<CFDictionary>?
    typealias MergeChannels = @convention(c) (
        CFMutableDictionary,
        CFDictionary,
        UnsafeRawPointer?
    ) -> Void
    typealias CreateSubscription = @convention(c) (
        UnsafeRawPointer?,
        CFMutableDictionary,
        UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>?,
        UInt64,
        UnsafeRawPointer?
    ) -> UnsafeMutableRawPointer?
    typealias CreateSamples = @convention(c) (
        UnsafeMutableRawPointer,
        CFMutableDictionary,
        UnsafeRawPointer?
    ) -> Unmanaged<CFDictionary>?
    typealias CreateSamplesDelta = @convention(c) (
        CFDictionary,
        CFDictionary,
        UnsafeRawPointer?
    ) -> Unmanaged<CFDictionary>?
    typealias ChannelString = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    typealias IntegerValue = @convention(c) (CFDictionary, Int32) -> Int64

    let copyAllChannels: CopyAllChannels
    let copyChannelsInGroup: CopyChannelsInGroup?
    let mergeChannels: MergeChannels?
    let createSubscription: CreateSubscription
    let createSamples: CreateSamples
    let createSamplesDelta: CreateSamplesDelta

    private let handle: UnsafeMutableRawPointer
    private let channelGroup: ChannelString
    private let channelName: ChannelString
    private let channelUnit: ChannelString
    private let integerValue: IntegerValue

    init?() {
        guard let handle = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY | RTLD_LOCAL) else {
            return nil
        }
        guard let copyAllChannels = Self.resolve("IOReportCopyAllChannels", from: handle, as: CopyAllChannels.self),
              let createSubscription = Self.resolve("IOReportCreateSubscription", from: handle, as: CreateSubscription.self),
              let createSamples = Self.resolve("IOReportCreateSamples", from: handle, as: CreateSamples.self),
              let createSamplesDelta = Self.resolve("IOReportCreateSamplesDelta", from: handle, as: CreateSamplesDelta.self),
              let channelGroup = Self.resolve("IOReportChannelGetGroup", from: handle, as: ChannelString.self),
              let channelName = Self.resolve("IOReportChannelGetChannelName", from: handle, as: ChannelString.self),
              let channelUnit = Self.resolve("IOReportChannelGetUnitLabel", from: handle, as: ChannelString.self),
              let integerValue = Self.resolve("IOReportSimpleGetIntegerValue", from: handle, as: IntegerValue.self)
        else {
            dlclose(handle)
            return nil
        }

        self.handle = handle
        self.copyAllChannels = copyAllChannels
        self.copyChannelsInGroup = Self.resolve(
            "IOReportCopyChannelsInGroup",
            from: handle,
            as: CopyChannelsInGroup.self
        )
        self.mergeChannels = Self.resolve(
            "IOReportMergeChannels",
            from: handle,
            as: MergeChannels.self
        )
        self.createSubscription = createSubscription
        self.createSamples = createSamples
        self.createSamplesDelta = createSamplesDelta
        self.channelGroup = channelGroup
        self.channelName = channelName
        self.channelUnit = channelUnit
        self.integerValue = integerValue
    }

    deinit {
        dlclose(handle)
    }

    func makePowerChannels() -> CFMutableDictionary? {
        guard let sourceReport = copyEnergyGroupChannels()
            ?? copyAllChannels(
                IOReportAPIOption.default,
                IOReportAPIOption.default
            )?.takeRetainedValue(),
              let source = channelArray(in: sourceReport) else {
            return nil
        }

        var callbacks = kCFTypeArrayCallBacks
        guard let selected = CFArrayCreateMutable(kCFAllocatorDefault, 0, &callbacks) else {
            return nil
        }

        for index in 0..<CFArrayGetCount(source) {
            guard let pointer = CFArrayGetValueAtIndex(source, index) else { continue }
            let channel = unsafeBitCast(pointer, to: CFDictionary.self)
            let group = string(from: channelGroup(channel))
            if (group == "Energy Model" || group == "Energy Counters"),
               isPowerChannel(string(from: channelName(channel))) {
                CFArrayAppendValue(selected, pointer)
            }
        }

        guard CFArrayGetCount(selected) > 0,
              let channels = CFDictionaryCreateMutableCopy(
                kCFAllocatorDefault,
                CFDictionaryGetCount(sourceReport),
                sourceReport
              ) else {
            return nil
        }

        let key = "IOReportChannels" as CFString
        CFDictionarySetValue(
            channels,
            Unmanaged.passUnretained(key).toOpaque(),
            Unmanaged.passUnretained(selected).toOpaque()
        )
        return channels
    }

    private func copyEnergyGroupChannels() -> CFDictionary? {
        guard let copyChannelsInGroup else { return nil }
        let energyModel = copyChannelsInGroup(
            "Energy Model" as CFString,
            nil,
            IOReportAPIOption.default,
            IOReportAPIOption.default,
            IOReportAPIOption.default
        )?.takeRetainedValue()
        let energyCounters = copyChannelsInGroup(
            "Energy Counters" as CFString,
            nil,
            IOReportAPIOption.default,
            IOReportAPIOption.default,
            IOReportAPIOption.default
        )?.takeRetainedValue()

        let hasModel = energyModel.flatMap(channelArray).map { CFArrayGetCount($0) > 0 } ?? false
        let hasCounters = energyCounters.flatMap(channelArray).map { CFArrayGetCount($0) > 0 } ?? false

        if hasModel, hasCounters,
           let energyModel,
           let energyCounters,
           let mergeChannels,
           let merged = CFDictionaryCreateMutableCopy(
                kCFAllocatorDefault,
                CFDictionaryGetCount(energyModel),
                energyModel
           ) {
            mergeChannels(merged, energyCounters, nil)
            return merged
        }
        if hasModel { return energyModel }
        if hasCounters { return energyCounters }
        return nil
    }

    func energySamples(in report: CFDictionary) -> [IOReportEnergySample] {
        guard let channels = channelArray(in: report) else { return [] }

        return (0..<CFArrayGetCount(channels)).compactMap { index in
            guard let pointer = CFArrayGetValueAtIndex(channels, index) else { return nil }
            let channel = unsafeBitCast(pointer, to: CFDictionary.self)
            return IOReportEnergySample(
                channel: string(from: channelName(channel)),
                unit: string(from: channelUnit(channel)),
                energy: integerValue(channel, IOReportAPIOption.defaultValueIndex)
            )
        }
    }

    private func channelArray(in report: CFDictionary) -> CFArray? {
        let key = "IOReportChannels" as CFString
        guard let pointer = CFDictionaryGetValue(
            report,
            Unmanaged.passUnretained(key).toOpaque()
        ) else {
            return nil
        }
        let value = unsafeBitCast(pointer, to: CFTypeRef.self)
        guard CFGetTypeID(value) == CFArrayGetTypeID() else { return nil }
        return unsafeBitCast(pointer, to: CFArray.self)
    }

    private func string(from value: Unmanaged<CFString>?) -> String {
        value.map { $0.takeUnretainedValue() as String } ?? ""
    }

    private func isPowerChannel(_ channel: String) -> Bool {
        let base = IOReportPowerDecoder.baseChannelName(channel)
        return base == "CPU Energy"
            || base == "GPU Energy"
            || base.hasPrefix("ANE")
            || base.hasPrefix("DRAM")
            || base.hasPrefix("GPU SRAM")
            || base.hasPrefix("DISPEXT")
            || base.hasPrefix("DISP")
    }

    private static func resolve<T>(
        _ name: String,
        from handle: UnsafeMutableRawPointer,
        as type: T.Type
    ) -> T? {
        guard let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }
}

private enum IOReportSampling {
    static let validWindow = 0.05...5.0
    static let minimumRefreshInterval: TimeInterval = 0.75
    static let maximumZeroPMGRHoldover: TimeInterval = 3.0
}

private enum IOReportChannelScope {
    static let diePrefix = "DIE_"
    static let firstDieIndex = 0
}

private enum IOReportEnergyScale {
    static let millijoulesPerJoule = 1_000.0
    static let microjoulesPerJoule = 1_000_000.0
    static let nanojoulesPerJoule = 1_000_000_000.0
}

private enum IOReportAPIOption {
    static let `default`: UInt64 = 0
    static let defaultValueIndex: Int32 = 0
}
