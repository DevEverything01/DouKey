import CoreAudio
import Foundation
import IOKit
import IOKit.hid
import RemoteCore

/// Scope the HID manager to the unique USB port and consumer-control
/// collection. Input value filters alone do not limit exclusive access.
final class USB {
    enum State: Equatable { case off, waiting, needsAccess, busy, live }
    enum Inventory: Equatable {
        case missing, multiple, single(location: UInt32?, product: UInt32, family: ReceiverFamily)
        var attached: Bool {
            if case .single = self { return true }
            return false
        }
        var family: ReceiverFamily? {
            if case .single(_, _, let family) = self { return family }
            return nil
        }

        var summary: String {
            switch self {
            case .missing: "missing"
            case .multiple: "multiple"
            case .single(_, let product, let family): "\(family.rawValue) (\(String(product, radix: 16)))"
            }
        }

        mutating func include(vendor: UInt32, product: UInt32, name: String?, location: UInt32?) {
            guard let family = ReceiverFamily.identify(vendor: vendor, product: product, name: name) else { return }
            guard self == .missing else { self = .multiple; return }
            self = .single(location: location == 0 ? nil : location, product: product, family: family)
        }

        var buttonEndpoint: (port: UInt32, product: UInt32)? {
            guard case .single(let port?, let product, let family) = self, port != 0,
                family.allowsButtonMatching,
                ReceiverFamily.identify(vendor: Shutter.vendor, product: product, name: nil) == family
            else { return nil }
            return (port, product)
        }
    }
    var changed: () -> Void = {}
    var invalidTime: () -> Void = {}
    private var activeInventory = Inventory.missing
    var edge: (Bool, Int) -> Void = { _, _ in }
    private var manager: IOHIDManager?
    private var source: IOHIDDevice?
    private var shutter = Shutter()
    private(set) var sawPress = false
    private var retryAt = 0
    var checkAt: Int? { state == .busy ? retryAt : nil }
    private(set) var state: State = .off {
        didSet { if oldValue != state { changed() } }
    }

    static var allowed: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    static var needsPrompt: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeUnknown
    }

    static func request() { _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }

    static var inventory: Inventory {
        guard let description = IOServiceMatching("IOUSBHostDevice") else { return .missing }
        let identifiers = ["idVendor": Shutter.vendor] as CFDictionary
        let key = kIOPropertyMatchKey as CFString
        CFDictionarySetValue(
            description, Unmanaged.passUnretained(key).toOpaque(),
            Unmanaged.passUnretained(identifiers).toOpaque())
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IOServiceGetMatchingServices(kIOMainPortDefault, description, &iterator) == KERN_SUCCESS else {
            return .missing
        }
        defer { IOObjectRelease(iterator) }
        var result = Inventory.missing
        while true {
            let item = IOIteratorNext(iterator)
            guard item != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(item) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(item, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard let product = property("idProduct") as? NSNumber,
                let vendor = property("idVendor") as? NSNumber else { continue }
            result.include(vendor: vendor.uint32Value, product: product.uint32Value,
                           name: property("USB Product Name") as? String,
                           location: (property("locationID") as? NSNumber)?.uint32Value)
        }
        guard IOIteratorIsValid(iterator) != 0 else { return .missing }
        return result
    }

    func refresh(_ inventory: Inventory) {
        guard let endpoint = inventory.buttonEndpoint else { stop(.waiting); return }
        if activeInventory != .missing && activeInventory != inventory { stop(.waiting) }
        guard Self.allowed else { stop(.needsAccess); return }
        guard uptimeMS() >= retryAt else { return }
        // A callback can report an error after IOHIDManagerOpen succeeded.
        // Tear that manager down outside its callback before trying again.
        if state == .busy, manager != nil { stop(.waiting) }
        guard manager == nil else { return }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        IOHIDManagerSetDeviceMatching(
            m,
            [
                kIOHIDVendorIDKey: Shutter.vendor, kIOHIDProductIDKey: endpoint.product,
                kIOHIDPrimaryUsagePageKey: 12, kIOHIDPrimaryUsageKey: 1,
                kIOHIDTransportKey: "USB", kIOHIDLocationIDKey: endpoint.port,
            ] as CFDictionary)
        IOHIDManagerSetInputValueMatchingMultiple(
            m,
            [0xe9, 0xea].map {
                [kIOHIDElementUsagePageKey: 12, kIOHIDElementUsageKey: $0]
            } as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(
            m,
            { context, result, _, device in
                guard let context else { return }
                MainActor.assumeIsolated {
                    let usb = Unmanaged<USB>.fromOpaque(context).takeUnretainedValue()
                    guard usb.manager != nil, usb.source == nil else { return }
                    guard result == kIOReturnSuccess else { usb.failed(); return }
                    guard let elements = IOHIDDeviceCopyMatchingElements(device, nil, 0) as? [IOHIDElement],
                        elements.contains(where: {
                            Shutter.supports(page: IOHIDElementGetUsagePage($0), usage: IOHIDElementGetUsage($0))
                        })
                    else { return }
                    usb.source = device
                    usb.state = .live
                }
            }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(
            m,
            { context, _, _, device in
                guard let context else { return }
                MainActor.assumeIsolated {
                    let usb = Unmanaged<USB>.fromOpaque(context).takeUnretainedValue()
                    guard usb.source == device else { return }
                    usb.source = nil
                    usb.sawPress = false
                    usb.shutter = Shutter()
                    usb.state = .waiting
                }
            }, context)
        IOHIDManagerRegisterInputValueCallback(
            m,
            { context, result, _, value in
                guard let context else { return }
                MainActor.assumeIsolated {
                    let usb = Unmanaged<USB>.fromOpaque(context).takeUnretainedValue()
                    guard usb.manager != nil else { return }
                    guard result == kIOReturnSuccess else { usb.failed(); return }
                    usb.handle(value)
                }
            }, context)
        activeInventory = inventory
        manager = m
        state = .waiting
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        guard IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeSeizeDevice)) == kIOReturnSuccess else {
            stop(.busy)
            retryAt = uptimeMS() + 3_000
            return
        }
    }

    private func failed() {
        retryAt = uptimeMS() + 3_000
        state = .busy
    }

    private func handle(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        guard state == .live, IOHIDElementGetDevice(element) == source else { return }
        let page = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        if let pressed = shutter.edge(page: page, usage: usage, pressed: IOHIDValueGetIntegerValue(value) != 0) {
            let ticks = IOHIDValueGetTimeStamp(value)
            guard ticks != 0 else { invalidTime(); return }
            let ms = Int(AudioConvertHostTimeToNanos(ticks) / 1_000_000)
            if pressed { sawPress = true }
            edge(pressed, ms)
        }
    }

    func stop(_ reason: State = .off) {
        retryAt = 0
        if let manager {
            self.manager = nil
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        activeInventory = .missing
        sawPress = false
        source = nil
        shutter = Shutter()
        state = reason
    }
}
