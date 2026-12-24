import AudioToolbox
import LetItCookCore
import CoreAudio

/// Mutes every output device, not only the current one, so unplugged headphones
/// don't hand the sound back to the speakers.
enum Sound {
    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let mute = kAudioDevicePropertyMute, volume = kAudioHardwareServiceDeviceProperty_VirtualMainVolume

    private static func get<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var a = address(selector), value = initial, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr ? value : nil
    }

    @discardableResult
    private static func set<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ new: T) -> Bool {
        var a = address(selector), value = new, settable: DarwinBoolean = false
        guard AudioObjectHasProperty(id, &a), AudioObjectIsPropertySettable(id, &a, &settable) == noErr, settable.boolValue else { return false }
        return AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    private static func outputs() -> [(id: AudioObjectID, uid: String)] {
        var a = address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var streams = address(kAudioDevicePropertyStreams), bytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr, bytes > 0 else { return nil }
            var u = address(kAudioDevicePropertyDeviceUID, kAudioObjectPropertyScopeGlobal), uid: Unmanaged<CFString>?
            var n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &u, 0, nil, &n, &uid) == noErr, let uid else { return nil }
            return (id, uid.takeRetainedValue() as String)
        }
    }

    /// Finds what to silence and records it, without changing anything yet.
    static func plan(into session: inout Session) {
        for (id, uid) in outputs() where !session.muted.contains(uid) && session.volumes[uid] == nil {
            if let on: UInt32 = get(id, mute, 0) {
                if on == 0 { session.muted.append(uid) }
            } else if let v: Float32 = get(id, volume, 0), v > 0 {
                session.volumes[uid] = v
            }
        }
    }

    static func silence(_ session: Session) {
        for (id, uid) in outputs() {
            if session.muted.contains(uid) { set(id, mute, UInt32(1)) }
            if session.volumes[uid] != nil { set(id, volume, Float32(0)) }
        }
    }

    static func restore(_ session: Session) {
        for (id, uid) in outputs() {
            if session.muted.contains(uid) { set(id, mute, UInt32(0)) }
            if let v = session.volumes[uid] { set(id, volume, v) }
        }
    }

    static func onDevicesChanged(_ body: @escaping () -> Void) {
        var a = address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(system, &a, .main) { _, _ in body() }
    }
}
