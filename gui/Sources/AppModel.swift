// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Issen Software Group

import AppKit
import Darwin
import Combine

/// What the radio is doing, from the user's point of view.
enum LinkPhase: Equatable {
    case noDriver, disconnected, scanning, connecting, connected

    var label: String {
        switch self {
        case .noDriver: return "Driver not loaded"
        case .disconnected: return "Not connected"
        case .scanning: return "Scanning…"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        }
    }
}

struct WiFiNetwork: Identifiable, Hashable {
    var id: String { bssid }
    let ssid: String
    let bssid: String
    let bssidBytes: [UInt8]
    let channel: Int
    let rssi: Int
    let secured: Bool

    var displayName: String { ssid.isEmpty ? "Hidden network" : ssid }

    /// Signal strength indicator (1 to 4 bars)
    var signalBars: String {
        switch rssi {
        case (-55)...: return "••••"
        case (-67)...: return "•••"
        case (-78)...: return "••"
        default: return "•"
        }
    }
}

/// Single source of truth for the UI. Talks to RTL8723BEWiFi.kext through its IOUserClient.
@MainActor
final class AppModel: ObservableObject {
    // Environment
    @Published var hardwarePresent = false
    @Published var bootArgPresent = false
    @Published var driverLoaded = false

    // Link status
    @Published var phase: LinkPhase = .noDriver
    @Published var macAddress = ""
    @Published var ssid = ""
    @Published var bssid = ""
    @Published var channel = 0
    @Published var rssi = -100
    @Published var antenna = 1
    @Published var interfaceName = ""
    @Published var ipAddress = ""

    // Scan / join
    @Published var networks: [WiFiNetwork] = []
    @Published var isScanning = false
    @Published var lastScan: Date?
    @Published var joiningNetwork: WiFiNetwork?
    @Published var isBusy = false
    @Published var alertMessage: String?

    private var timer: Timer?
    private var lastState: UInt32 = .max

    init() {
        refreshEnvironment()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    // MARK: - Polling

    func refreshEnvironment() {
        hardwarePresent = rtl_hardware_present() == 1
        var size = 0
        sysctlbyname("kern.bootargs", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("kern.bootargs", &buffer, &size, nil, 0)
        let bootArgs = String(cString: buffer)
        bootArgPresent = bootArgs.split(separator: " ").contains("rtl8723be_experimental=1")
    }

    func refresh() {
        var conn: io_connect_t = 0
        guard rtl_open_client(&conn) == 0 else {
            driverLoaded = false
            phase = .noDriver
            interfaceName = ""
            ipAddress = ""
            return
        }
        defer { rtl_close_client(conn) }
        driverLoaded = true

        var st = RTL8723BEStatus()
        guard rtl_get_status(conn, &st) == 0 else { return }
        macAddress = Self.mac(st.mac)
        bssid = Self.mac(st.bssid)
        ssid = withUnsafeBytes(of: st.ssid) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        channel = Int(st.channel)
        rssi = Int(st.rssi)
        antenna = st.antenna == 2 ? 2 : 1

        lastState = st.state
        switch st.state {
        case 5: phase = .connected
        case 2, 3, 4: phase = .connecting
        case 1: phase = .scanning
        default: phase = isScanning ? .scanning : .disconnected
        }

        updateInterface()
    }

    private func updateInterface() {
        var name = [CChar](repeating: 0, count: 32)
        interfaceName = rtl_copy_bsd_name(&name, name.count) == 0 ? String(cString: name) : ""
        guard !interfaceName.isEmpty else { return }

        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return }
        defer { freeifaddrs(ifap) }
        var address = ""
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard String(cString: ifa.ifa_name) == interfaceName, let sa = ifa.ifa_addr else { continue }
            if sa.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                address = String(cString: host)
            }
        }
        ipAddress = address
    }

    // MARK: - Actions

    func scan() async {
        guard driverLoaded, !isScanning else { return }
        isScanning = true
        phase = .scanning
        let result: (Int32, [WiFiNetwork]) = await Task.detached {
            var conn: io_connect_t = 0
            guard rtl_open_client(&conn) == 0 else { return (-1, []) }
            defer { rtl_close_client(conn) }
            let rc = rtl_trigger_scan(conn)
            var raw = RTL8723BEScanResults()
            guard rc == 0, rtl_get_scan_results(conn, &raw) == 0 else { return (rc, []) }
            return (0, Self.parse(raw))
        }.value
        isScanning = false
        if result.0 == 0 {
            networks = result.1
            lastScan = Date()
        } else {
            alertMessage = "Scan failed (IOReturn 0x\(String(UInt32(bitPattern: result.0), radix: 16)))."
        }
        refresh()
    }

    func join(_ network: WiFiNetwork, password: String) async {
        isBusy = true
        defer { isBusy = false }
        var params = RTL8723BEConnectParams()
        withUnsafeMutableBytes(of: &params.ssid) { buf in
            let bytes = Array(network.ssid.utf8.prefix(Int(RTL8723BE_MAX_SSID_LEN)))
            buf.copyBytes(from: bytes)
        }
        withUnsafeMutableBytes(of: &params.passphrase) { buf in
            let bytes = Array(password.utf8.prefix(Int(RTL8723BE_MAX_PASSPHRASE_LEN)))
            buf.copyBytes(from: bytes)
        }
        let b = network.bssidBytes
        if b.count == 6 { params.bssid = (b[0], b[1], b[2], b[3], b[4], b[5]) }
        let paramsCopy = params
        let rc: Int32 = await Task.detached {
            var conn: io_connect_t = 0
            guard rtl_open_client(&conn) == 0 else { return -1 }
            defer { rtl_close_client(conn) }
            var p = paramsCopy
            return rtl_connect_ap(conn, &p)
        }.value
        guard rc == 0 else {
            alertMessage = rc == Int32(bitPattern: 0xE00002C2)
                ? "The password must be 8–63 characters."
                : "The driver refused the request (IOReturn 0x\(String(UInt32(bitPattern: rc), radix: 16)))."
            return
        }

        // Wait for connection state
        for _ in 0..<30 {
            try? await Task.sleep(for: .milliseconds(500))
            refresh()
            if phase == .connected { return }
            if phase == .disconnected { break }
        }
        if phase != .connected {
            alertMessage = "Could not join \(network.displayName). Check password and range."
        }
    }

    func disconnect() async {
        await Task.detached {
            var conn: io_connect_t = 0
            guard rtl_open_client(&conn) == 0 else { return }
            defer { rtl_close_client(conn) }
            _ = rtl_disconnect_ap(conn)
        }.value
        refresh()
    }

    // MARK: - Helpers

    nonisolated private static func parse(_ raw: RTL8723BEScanResults) -> [WiFiNetwork] {
        var copy = raw
        let count = min(Int(copy.count), Int(RTL8723BE_MAX_SCAN_APS))
        return withUnsafeBytes(of: &copy.aps) { buf in
            let aps = buf.bindMemory(to: RTL8723BEDiscoveredAP.self)
            return (0..<count).map { i -> WiFiNetwork in
                var ap = aps[i]
                let ssid = withUnsafeBytes(of: &ap.ssid) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
                let b = [ap.bssid.0, ap.bssid.1, ap.bssid.2, ap.bssid.3, ap.bssid.4, ap.bssid.5]
                return WiFiNetwork(ssid: ssid, bssid: Self.mac(ap.bssid), bssidBytes: b,
                                   channel: Int(ap.channel), rssi: Int(ap.rssi), secured: ap.is_wpa2 != 0)
            }
            .sorted { $0.rssi > $1.rssi }
        }
    }

    nonisolated static func mac(_ m: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)) -> String {
        String(format: "%02x:%02x:%02x:%02x:%02x:%02x", m.0, m.1, m.2, m.3, m.4, m.5)
    }
}