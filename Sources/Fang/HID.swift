import Foundation
import IOKit
import IOKit.hid
import FangCore

private func ioCode(_ value: UInt32) -> IOReturn { IOReturn(bitPattern: value) }

func hidInt(_ device: IOHIDDevice, _ key: String) -> Int {
    (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue ?? 0
}

/// One connected mouse (or its dongle) and the USB interface that takes settings.
struct FoundMouse {
    let id: String
    let product: Product
    let device: IOHIDDevice

    static func scan() -> [FoundMouse] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: Product.vendorID] as CFDictionary)
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return [] }

        var best: [String: (score: Int, mouse: FoundMouse)] = [:]
        for device in devices {
            // Only the interface with the 90-byte feature report takes settings.
            guard let product = Product.find(hidInt(device, kIOHIDProductIDKey)),
                  hidInt(device, kIOHIDMaxFeatureReportSizeKey) >= Report.size else { continue }
            let id = "\(product.pid)-\(hidInt(device, kIOHIDLocationIDKey))"
            let isMouse = hidInt(device, kIOHIDPrimaryUsagePageKey) == 1 && hidInt(device, kIOHIDPrimaryUsageKey) == 2
            let score = isMouse ? 2 : 1
            if score > (best[id]?.score ?? 0) {
                best[id] = (score, FoundMouse(id: id, product: product, device: device))
            }
        }
        return best.values.map(\.mouse).sorted { $0.id < $1.id }
    }
}

final class HIDTransport: Transport {
    private let device: IOHIDDevice

    init(_ device: IOHIDDevice) throws {
        self.device = device
        try HIDTransport.check(IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)))
    }

    deinit { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }

    func exchange(_ request: [UInt8], waitMicros: UInt32) throws -> [UInt8] {
        try HIDTransport.check(IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, 0, request, request.count))
        return try reread(waitMicros: waitMicros)
    }

    func reread(waitMicros: UInt32) throws -> [UInt8] {
        usleep(waitMicros)
        var buffer = [UInt8](repeating: 0, count: Report.size)
        var length: CFIndex = Report.size
        try HIDTransport.check(IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 0, &buffer, &length))
        guard length == Report.size else { throw MouseError.badAnswer }
        return buffer
    }

    private static func check(_ result: IOReturn) throws {
        switch result {
        case 0: return
        case ioCode(0xE000_02E2), ioCode(0xE000_02C1): throw MouseError.needsPermission   // not permitted, not privileged
        case ioCode(0xE000_02C0), ioCode(0xE000_02D9): throw MouseError.disconnected      // no device, not attached
        default: throw MouseError.io(result)
        }
    }
}

/// Counts raw movement and report rate per mouse, before macOS applies pointer acceleration.
final class MovementMonitor {
    struct Reading {
        var x = 0.0, y = 0.0
        var reports = 0
        var lastTime: UInt64 = 0
        var distance: Double { (x * x + y * y).squareRoot() }
    }

    private var manager: IOHIDManager?
    private var readings: [String: Reading] = [:]
    private var names: [UnsafeMutableRawPointer: String] = [:]

    func start() {
        guard manager == nil else { return }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(m, [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 2] as CFDictionary)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(m, { context, _, _, value in
            guard let context else { return }
            Unmanaged<MovementMonitor>.fromOpaque(context).takeUnretainedValue().handle(value)
        }, me)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = m
    }

    func stop() {
        guard let m = manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
        readings = [:]
        names = [:]
    }

    /// Returns what was counted since the last call, and starts again from zero.
    func take() -> [String: Reading] {
        defer { readings = [:] }
        return readings
    }

    private func handle(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        guard IOHIDElementGetUsagePage(element) == 1 else { return }
        let usage = IOHIDElementGetUsage(element)
        guard usage == 0x30 || usage == 0x31 else { return }
        let device = IOHIDElementGetDevice(element)
        let key = Unmanaged.passUnretained(device).toOpaque()
        let name = names[key] ?? {
            let pid = hidInt(device, kIOHIDProductIDKey)
            var n = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Other mouse"
            if hidInt(device, kIOHIDVendorIDKey) == Product.vendorID, let p = Product.find(pid) { n = p.family.name }
            names[key] = n
            return n
        }()
        var r = readings[name] ?? Reading()
        let amount = Double(IOHIDValueGetIntegerValue(value))
        if usage == 0x30 { r.x += amount } else { r.y += amount }
        let time = IOHIDValueGetTimeStamp(value)
        if time != r.lastTime { r.reports += 1; r.lastTime = time }
        readings[name] = r
    }
}

enum Permissions {
    static var inputMonitoring: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }
    static func askInputMonitoring() { _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }
}
