@preconcurrency import CoreBluetooth
import Foundation

/// CoreBluetooth's delegate for `BandCentral`. Callbacks arrive on the
/// actor's own queue, so each one runs on the actor straight away, in the
/// order it was sent. No task per callback: tasks could reorder
/// notifications.
final class CentralDelegate: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private weak var owner: BandCentral?

    init(owner: BandCentral) {
        self.owner = owner
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        owner?.onQueue { $0.didUpdateState(central) }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        // The dictionary isn't Sendable. The actor gets the same peripherals
        // back from the central by identifier.
        let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []).map(\.identifier)
        owner?.onQueue { $0.willRestore(central, peripherals: restored) }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString)
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let rssi = RSSI.intValue
        owner?.onQueue { $0.didDiscover(peripheral, services: services, localName: name, rssi: rssi) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        owner?.onQueue { $0.didConnect(peripheral) }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        owner?.onQueue { $0.didDisconnect(peripheral, error: error) }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?) {
        owner?.onQueue { $0.didDisconnect(peripheral, error: error) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        owner?.onQueue { $0.didDiscoverServices(peripheral, error: error) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        owner?.onQueue { $0.didDiscoverCharacteristics(peripheral, service: service, error: error) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: (any Error)?) {
        owner?.onQueue { $0.didUpdateNotificationState(peripheral, characteristic: characteristic, error: error) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        owner?.onQueue { $0.didUpdateValue(peripheral, characteristic: characteristic, error: error) }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        owner?.onQueue { $0.didWriteValue(peripheral, error: error) }
    }
}
