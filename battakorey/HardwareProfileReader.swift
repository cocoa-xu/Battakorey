import Foundation
import IOKit

struct HardwareProfile: Equatable {
    let machineName: String

    var isMacBook: Bool {
        machineName == "MacBook" || machineName.hasPrefix("MacBook ")
    }

    var isDesktopMac: Bool {
        switch machineName {
        case "Mac mini", "Mac Studio", "Mac Pro", "iMac", "iMac Pro":
            return true
        default:
            return false
        }
    }
}

enum HardwareProfileDecoder {
    private static let knownFamilies = [
        "MacBook Pro",
        "MacBook Air",
        "MacBook",
        "Mac Studio",
        "Mac mini",
        "Mac Pro",
        "iMac Pro",
        "iMac"
    ]

    static func decode(_ data: Data) -> HardwareProfile? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPHardwareDataType"] as? [[String: Any]],
              let machineName = items.first?["machine_name"] as? String else {
            return nil
        }
        return HardwareProfile(machineName: machineName)
    }

    static func decodeProductName(_ rawName: String) -> HardwareProfile? {
        let trimmed = rawName
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        guard !trimmed.isEmpty else { return nil }
        for family in knownFamilies {
            if trimmed == family || trimmed.hasPrefix("\(family) ") || trimmed.hasPrefix("\(family)(") {
                return HardwareProfile(machineName: family)
            }
        }
        return nil
    }
}

final class HardwareProfileReader {
    private let profileProvider: () -> HardwareProfile?
    private var hasReadProfile = false
    private var cachedProfile: HardwareProfile?

    init(
        timeout: TimeInterval = HardwareProfilePolicy.processTimeout,
        dataProvider: (() -> Data?)? = nil
    ) {
        if let dataProvider {
            self.profileProvider = {
                dataProvider().flatMap(HardwareProfileDecoder.decode)
            }
        } else {
            self.profileProvider = {
                Self.readDeviceTreeProfile()
                    ?? Self.runSystemProfiler(timeout: timeout).flatMap(HardwareProfileDecoder.decode)
            }
        }
    }

    func profile() -> HardwareProfile? {
        guard !hasReadProfile else { return cachedProfile }
        cachedProfile = profileProvider()
        hasReadProfile = true
        return cachedProfile
    }

    private static func readDeviceTreeProfile() -> HardwareProfile? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(entry) }

        guard let value = IORegistryEntryCreateCFProperty(
            entry,
            "product-name" as CFString,
            kCFAllocatorDefault,
            HardwareProfileRegistryOption.none
        )?.takeRetainedValue() else {
            return nil
        }

        let rawName: String?
        if let data = value as? Data {
            rawName = String(data: data, encoding: .utf8)
        } else if let text = value as? String {
            rawName = text
        } else {
            rawName = nil
        }
        return rawName.flatMap(HardwareProfileDecoder.decodeProductName)
    }

    private static func runSystemProfiler(timeout: TimeInterval) -> Data? {
        let process = Process()
        let pipe = Pipe()
        let completion = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPHardwareDataType", "-json"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.environment = ProcessInfo.processInfo.environment.merging([
            "LANG": "C",
            "LC_ALL": "C"
        ]) { _, forced in forced }
        process.terminationHandler = { _ in completion.signal() }

        do {
            try process.run()
        } catch {
            return nil
        }
        guard completion.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == HardwareProfileProcessStatus.success else { return nil }
        return pipe.fileHandleForReading.readDataToEndOfFile()
    }
}

private enum HardwareProfilePolicy {
    static let processTimeout: TimeInterval = 2
}

private enum HardwareProfileProcessStatus {
    static let success: Int32 = 0
}

private enum HardwareProfileRegistryOption {
    static let none: IOOptionBits = 0
}
