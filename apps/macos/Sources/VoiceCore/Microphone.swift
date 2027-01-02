import CoreAudio
import CryptoKit
import Foundation

package struct Microphone: Identifiable, Sendable {
    package let id: String
    package let name: String

    private static var devices: [AudioHardwareDevice] {
        (try? AudioHardwareSystem.shared.devices) ?? []
    }

    static var available: [Self] {
        devices.compactMap { device in
            guard let uid = try? device.uid, !uid.isEmpty, let name = try? device.name,
                  (try? device.isAlive) == true, (try? device.isHidden) != true,
                  (try? device.inputStreamConfiguration.contains { $0.mNumberChannels > 0 }) == true else { return nil }
            return Self(id: uid, name: name)
        }
    }

    static func choices(_ inputs: [Self], defaultID: String?) -> (devices: [Self], defaultName: String?) {
        let groups = Dictionary(grouping: inputs, by: \.name)
        var labels: [String: String] = [:]
        var used = Set(groups.keys)
        for (name, group) in groups where group.count > 1 {
            for device in group.sorted(by: { $0.id < $1.id }) {
                let code = SHA256.hash(data: Data(device.id.utf8)).prefix(4).map { String(format: "%02X", $0) }.joined()
                var label = "\(name)（\(code)）"
                while !used.insert(label).inserted { label += "′" }
                labels[device.id] = label
            }
        }
        let devices = inputs.map { Self(id: $0.id, name: labels[$0.id] ?? $0.name) }
        return (devices, devices.first { $0.id == defaultID }?.name)
    }

    // Core Audio matches the C function and context on removal. Never dereference a late callback's context.
    @MainActor private static var observers: [Int: AsyncStream<Void>.Continuation] = [:]
    @MainActor private static var nextID = 0
    private static let listener: AudioObjectPropertyListenerProc = { _, _, _, context in
        let id = Int(bitPattern: context)
        Task { @MainActor in observers[id]?.yield(()) }
        return noErr
    }

    @MainActor package static func observe(_ update: ([Self], String?) -> Void) async {
        let (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        nextID += 1
        let id = nextID
        let context = UnsafeMutableRawPointer(bitPattern: id)
        observers[id] = continuation
        let system = AudioObjectID(kAudioObjectSystemObject)
        let addresses = [PropertyAddress(kAudioHardwarePropertyDevices),
                         PropertyAddress(kAudioHardwarePropertyDefaultInputDevice)]
        let properties = [PropertyAddress(kAudioDevicePropertyStreamConfiguration, scope: kAudioObjectPropertyScopeInput),
                          PropertyAddress(kAudioDevicePropertyDeviceIsAlive), PropertyAddress(kAudioDevicePropertyIsHidden),
                          PropertyAddress(kAudioObjectPropertyName)]
        var observed = Set<AudioObjectID>()
        func remove(_ object: AudioObjectID, _ addresses: [AudioObjectPropertyAddress]) {
            for var address in addresses {
                let status = AudioObjectRemovePropertyListener(object, &address, listener, context)
                if status != noErr && status != kAudioHardwareBadObjectError {
                    NSLog("Core Audio listener removal failed (%d)", status)
                }
            }
        }
        func observeDevices(_ ids: Set<AudioObjectID>) {
            for device in observed.subtracting(ids) {
                remove(device, properties)
            }
            for device in ids.subtracting(observed) {
                for var property in properties {
                    AudioObjectAddPropertyListener(device, &property, listener, context)
                }
            }
            observed = ids
        }
        for var address in addresses {
            AudioObjectAddPropertyListener(system, &address, listener, context)
        }
        defer {
            observers[id] = nil
            observeDevices([])
            remove(system, addresses)
        }
        continuation.yield(())
        for await _ in changes {
            observeDevices(Set(devices.map(\.id)))
            let inputs = choices(available, defaultID: try? AudioHardwareSystem.shared.defaultInputDevice?.uid)
            update(inputs.devices, inputs.defaultName)
        }
    }
}
