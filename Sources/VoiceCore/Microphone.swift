import CoreAudio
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

    static var defaultName: String? {
        try? AudioHardwareSystem.shared.defaultInputDevice?.name
    }

    @MainActor package static func observe(_ update: ([Self], String?) -> Void) async {
        let (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let listener: AudioObjectPropertyListenerBlock = { _, _ in continuation.yield(()) }
        let systemID = AudioObjectID(kAudioObjectSystemObject)
        let addresses = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice].map {
            AudioObjectPropertyAddress(mSelector: $0, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        }
        let properties = [kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyDeviceIsAlive,
                          kAudioDevicePropertyIsHidden, kAudioObjectPropertyName].map {
            AudioObjectPropertyAddress(mSelector: $0, mScope: kAudioObjectPropertyScopeWildcard, mElement: 0)
        }
        var observed = Set<AudioObjectID>()
        func observeDevices(_ ids: Set<AudioObjectID>) {
            for id in observed.subtracting(ids) {
                for var property in properties {
                    AudioObjectRemovePropertyListenerBlock(id, &property, .main, listener)
                }
            }
            for id in ids.subtracting(observed) {
                for var property in properties {
                    AudioObjectAddPropertyListenerBlock(id, &property, .main, listener)
                }
            }
            observed = ids
        }
        for var address in addresses {
            AudioObjectAddPropertyListenerBlock(systemID, &address, .main, listener)
        }
        defer {
            observeDevices([])
            for var address in addresses {
                AudioObjectRemovePropertyListenerBlock(systemID, &address, .main, listener)
            }
        }
        continuation.yield(())
        for await _ in changes {
            observeDevices(Set(devices.map(\.id)))
            update(available, defaultName)
        }
    }
}
