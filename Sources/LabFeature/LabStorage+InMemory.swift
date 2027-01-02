import Synchronization

extension LabStorage {
    /// Forgets everything when it goes: for tests and previews.
    static func inMemory() -> LabStorage {
        final class Memory: Sendable {
            let authority = Mutex<[UInt8]?>(nil)
            let devices = Mutex<[DeviceRecord]>([])
            let token = Mutex<[UInt8]?>(nil)
        }
        let memory = Memory()
        return LabStorage(
            loadAuthority: { memory.authority.withLock { $0 } },
            saveAuthority: { bytes in memory.authority.withLock { $0 = bytes } },
            loadDevices: { memory.devices.withLock { $0 } },
            saveDevices: { devices in memory.devices.withLock { $0 = devices } },
            loadAgentToken: { memory.token.withLock { $0 } },
            saveAgentToken: { bytes in memory.token.withLock { $0 = bytes } })
    }
}
