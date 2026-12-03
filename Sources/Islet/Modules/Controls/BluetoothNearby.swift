import Foundation
import IOBluetooth

/// A device in range that isn't paired with this Mac yet, as Bluetooth Settings' Nearby Devices shows them.
struct NearbyDevice: Identifiable, Equatable, Sendable {
    var id: String          // address
    var name: String
    var icon: String
}

/// Bluetooth page, 2.0: finds accessories nearby while the page is open and pairs one when asked, as Bluetooth
/// Settings does. IOBluetooth's inquiry finds "classic" Bluetooth devices (most headphones, speakers, keyboards, mice);
/// accessories that only speak Bluetooth LE don't answer it, so those still pair in Bluetooth Settings.
/// The search stops when the page closes, as it keeps the radio busy.
@MainActor @Observable
final class BluetoothNearby: NSObject {
    private(set) var devices: [NearbyDevice] = []
    private(set) var searching = false
    /// The device being paired, and the code to show while it is.
    private(set) var pairing: Pairing?
    var error: String?
    /// A device was paired (the paired list should refresh).
    @ObservationIgnored var onPaired: (() -> Void)?

    struct Pairing: Equatable {
        var id: String
        var name: String
        /// The code to type on the device (a keyboard) or to compare with the one it shows.
        var code: String?
        /// The device shows `code` too: Pair and Cancel instead of "type this code".
        var compare = false
    }

    @ObservationIgnored private var inquiry: IOBluetoothDeviceInquiry?
    @ObservationIgnored private var pairer: IOBluetoothDevicePair?
    @ObservationIgnored private var wanted = false
    @ObservationIgnored private var restart: Task<Void, Never>?

    func start() {
        guard !wanted else { return }
        wanted = true
        error = nil
        startInquiry()
    }

    func stop() {
        wanted = false
        restart?.cancel(); restart = nil
        inquiry?.stop(); inquiry = nil
        searching = false
        if pairing != nil { cancelPairing() }
        devices = []
    }

    private func startInquiry() {
        guard wanted, inquiry == nil, pairing == nil, let q = IOBluetoothDeviceInquiry(delegate: self) else { return }
        q.inquiryLength = 8
        q.updateNewDeviceNames = true
        inquiry = q
        searching = q.start() == kIOReturnSuccess
        if !searching { inquiry = nil }
    }

    /// An inquiry lasts about 8 s; another starts a moment after, for as long as the page is open.
    private func inquiryEnded() {
        inquiry = nil
        searching = false
        restart?.cancel()
        restart = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.startInquiry()
        }
    }

    private func found(id: String, name: String, major: UInt32) {
        guard !name.isEmpty, BluetoothController.isAccessory(name: name, major: major) else { return }
        let d = NearbyDevice(id: id, name: name, icon: BluetoothController.icon(name: name, major: major))
        if let i = devices.firstIndex(where: { $0.id == id }) { devices[i] = d } else { devices.append(d) }
    }

    // MARK: Pairing

    func pair(_ n: NearbyDevice) {
        guard pairing == nil, let d = IOBluetoothDevice(addressString: n.id), let p = IOBluetoothDevicePair(device: d) else { return }
        // The inquiry and a pairing fight over the radio.
        restart?.cancel(); restart = nil
        inquiry?.stop(); inquiry = nil; searching = false
        error = nil
        p.delegate = self
        pairer = p
        pairing = Pairing(id: n.id, name: n.name)
        if p.start() != kIOReturnSuccess { finished(ok: false) }
    }

    func cancelPairing() {
        pairer?.stop(); pairer = nil
        pairing = nil
        startInquiry()
    }

    /// Pair or Cancel, for a code the device shows too.
    func confirm(_ yes: Bool) {
        pairer?.replyUserConfirmation(yes)
        if !yes { cancelPairing() }
    }

    private func finished(ok: Bool) {
        guard let p = pairing else { return }
        pairer = nil
        pairing = nil
        if ok {
            devices.removeAll { $0.id == p.id }
            let address = p.id
            DispatchQueue.global(qos: .userInitiated).async { _ = IOBluetoothDevice(addressString: address)?.openConnection() }
            onPaired?()
            Task { [weak self] in try? await Task.sleep(for: .seconds(2)); self?.onPaired?() }
        } else {
            error = "Couldn't pair \(p.name). Make sure it's in pairing mode."
        }
        startInquiry()
    }

    /// An older keyboard asks for a PIN, typed on it; other older devices mostly use 0000.
    private func pinRequested() {
        guard var p = pairing, let pairer else { return }
        let keyboard = p.name.localizedCaseInsensitiveContains("keyboard")
            || IOBluetoothDevice(addressString: p.id)?.deviceClassMajor == 5
        let digits = keyboard ? String(format: "%06u", UInt32.random(in: 0..<1_000_000)) : "0000"
        var pin = BluetoothPINCode()
        withUnsafeMutableBytes(of: &pin.data) { buf in
            for (i, c) in digits.utf8.enumerated() where i < buf.count { buf[i] = c }
        }
        pairer.replyPINCode(ByteCount(digits.count), pinCode: &pin)
        if keyboard { p.code = digits; p.compare = false; pairing = p }
    }
}

extension BluetoothNearby: IOBluetoothDeviceInquiryDelegate {
    nonisolated func deviceInquiryDeviceFound(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!) {
        report(device)
    }

    nonisolated func deviceInquiryDeviceNameUpdated(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!, devicesRemaining: UInt32) {
        report(device)
    }

    nonisolated func deviceInquiryComplete(_ sender: IOBluetoothDeviceInquiry!, error: IOReturn, aborted: Bool) {
        Task { @MainActor in self.inquiryEnded() }
    }

    nonisolated private func report(_ device: IOBluetoothDevice?) {
        guard let device, !device.isPaired(), let address = device.addressString else { return }
        let name = device.name ?? "", major = device.deviceClassMajor
        Task { @MainActor in self.found(id: address, name: name, major: major) }
    }
}

extension BluetoothNearby: IOBluetoothDevicePairDelegate {
    nonisolated func devicePairingPINCodeRequest(_ sender: Any!) {
        Task { @MainActor in self.pinRequested() }
    }

    /// Secure Simple Pairing with a screen on the device: compare the numbers.
    nonisolated func devicePairingUserConfirmationRequest(_ sender: Any!, numericValue: BluetoothNumericValue) {
        let code = String(format: "%06u", numericValue)
        Task { @MainActor in
            guard var p = self.pairing else { return }
            p.code = code; p.compare = true; self.pairing = p
        }
    }

    /// A keyboard: type the code on it, then Return.
    nonisolated func devicePairingUserPasskeyNotification(_ sender: Any!, passkey: BluetoothPasskey) {
        let code = String(format: "%06u", passkey)
        Task { @MainActor in
            guard var p = self.pairing else { return }
            p.code = code; p.compare = false; self.pairing = p
        }
    }

    nonisolated func devicePairingFinished(_ sender: Any!, error: IOReturn) {
        Task { @MainActor in self.finished(ok: error == kIOReturnSuccess) }
    }
}
