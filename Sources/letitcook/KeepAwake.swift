import IOKit.pwr_mgt

/// The same thing `caffeinate -di` does. macOS drops it by itself if we exit.
final class KeepAwake {
    private var ids: [IOPMAssertionID] = []

    func start(display: Bool) {
        let types = [kIOPMAssertPreventUserIdleSystemSleep] + (display ? [kIOPMAssertPreventUserIdleDisplaySleep] : [])
        for type in types {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "letitcook" as CFString, &id) == kIOReturnSuccess {
                ids.append(id)
            }
        }
    }

    func stop() { ids.forEach { IOPMAssertionRelease($0) }; ids = [] }
}
