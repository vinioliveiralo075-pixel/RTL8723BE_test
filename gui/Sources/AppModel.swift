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

enum LogLevel: Int, CaseIterable, Comparable {
    case info, warning, error
    static func < (a: LogLevel, b: LogLevel) -> Bool { a.rawValue < b.rawValue }
    var label: String {
        switch self {
        case .info: return "INFO"
        case .warning: return "WARN"
        case .error: return "ERROR"
        }
    }
}

struct LogEntry: Identifiable {
    let id = UUID()
    let date: Date
    let level: LogLevel
    let message: String
}

/// PHY mode constants (matching RTL8723BEBridge.h and RTL8723BE_ipc.h)
enum PhyMode: UInt8, CaseIterable {
    case unknown = 0
    case cck = 1     // 802.11b
    case ofdm = 2    // 802.11g
    case ht20 = 3    // 802.11n HT 20MHz

    var label: String {
        switch self {
        case .unknown: return "?"
        case .cck: return "b"
        case .ofdm: return "g"
        case .ht20: return "n"
        }
    }

    var fullLabel: String {
        switch self {
        case .unknown: return "Unknown"
        case .cck: return "802.11b (CCK)"
        case .ofdm: return "802.11g (OFDM)"
        case .ht20: return "802.11n (HT20)"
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
    let phyMode: PhyMode
    let mcsOrRate: UInt8

    var displayName: String { ssid.isEmpty ? "Hidden network" : ssid }
    /// 0...1 for the variable-value Wi-Fi symbol.
    var signalLevel: Double {
        switch rssi {
        case (-55)...: return 1.0
        case (-67)...: return 0.7
        case (-78)...: return 0.4
        default: return 0.15
        }
    }

    /// Human-readable PHY badge: "b 11", "g 54", "n MCS7", etc.
    var phyBadge: String {
        switch phyMode {
        case .cck:
            // CCK rates: 1=1M, 2=2M, 4=5.5M, 8=11M (in 500kbps units)
            let rates = [0: "1", 1: "2", 2: "5.5", 3: "11"]
            return "b \(rates[Int(mcsOrRate)] ?? "\(mcsOrRate)")"
        case .ofdm:
            // OFDM rates: 6=12, 9=18, 12=24, 18=36, 24=48, 36=54 (in 500kbps units)
            let rates = [6: "6", 9: "9", 12: "12", 18: "18", 24: "24", 36: "36", 48: "48", 54: "54"]
            return "g \(rates[Int(mcsOrRate)] ?? "\(mcsOrRate)")"
        case .ht20:
            return "n MCS\(mcsOrRate)"
        case .unknown:
            return "? \(mcsOrRate)"
        }
    }
}

struct Throughput {
    var receiveBitsPerSecond: Double = 0
    var transmitBitsPerSecond: Double = 0
    var totalReceived: UInt64 = 0
    var totalSent: UInt64 = 0
}

/// Single source of truth for the UI. Talks to RTL8723BEWiFi.kext through its IOUserClient.
@MainActor
final class AppModel: ObservableObject {
    // Environment / onboarding
    @Published var hardwarePresent = false
    @Published var bootArgPresent = false
    @Published var driverLoaded = false
    @Published var driverVersion: String?

    // Link
    @Published var phase: LinkPhase = .noDriver
    @Published var macAddress = ""
    @Published var ssid = ""
    @Published var bssid = ""
    @Published var channel = 0
    @Published var rssi = -100
    @Published var antenna = 2
    @Published var interfaceName = ""
    @Published var ipAddress = ""
    @Published var connectedSince: Date?
    @Published var throughput = Throughput()
    /// PHY mode of the current connection (populated from driver status when available)
    @Published var connectedPhyMode: PhyMode = .unknown
    @Published var connectedMcsOrRate: UInt8 = 0

    // Keychain for auto-reconnect
    private let keychain = KeychainManager.shared

    // Scan / join
    @Published var networks: [WiFiNetwork] = []
    @Published var isScanning = false
    @Published var lastScan: Date?
    @Published var joiningNetwork: WiFiNetwork?
    @Published var isBusy = false
    @Published var alertMessage: String?

    // Diagnostics
    @Published var diag: RTL8723BEDiag?

    // Log
    @Published var logs: [LogEntry] = []
    @Published var logLevelFilter: LogLevel = .info
    var filteredLogs: [LogEntry] { logs.filter { $0.level >= logLevelFilter } }

    private var timer: Timer?
    private var lastCounters: (rx: UInt64, tx: UInt64, at: Date)?
    private var lastState: UInt32 = .max

    init() {
        log("RTL8723BE Wi-Fi \(Vendor.appVersion) started on macOS "
            + ProcessInfo.processInfo.operatingSystemVersionString)
        refreshEnvironment()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    var connectedDuration: TimeInterval? {
        connectedSince.map { Date().timeIntervalSince($0) }
    }

    // MARK: - Logging

    func log(_ message: String, _ level: LogLevel = .info) {
        logs.append(LogEntry(date: Date(), level: level, message: message))
        if logs.count > 500 { logs.removeFirst(logs.count - 500) }
    }

    func clearLogs() { logs.removeAll() }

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
            if driverLoaded { log("Driver is no longer loaded.", .warning) }
            driverLoaded = false
            phase = .noDriver
            interfaceName = ""
            ipAddress = ""
            connectedSince = nil
            return
        }
        defer { rtl_close_client(conn) }
        if !driverLoaded {
            driverLoaded = true
            log("Connected to RTL8723BEWiFi.kext.")
            Task { await loadDriverVersion() }
        }

        var st = RTL8723BEStatus()
        guard rtl_get_status(conn, &st) == 0 else { return }
        macAddress = Self.mac(st.mac)
        bssid = Self.mac(st.bssid)
        ssid = withUnsafeBytes(of: st.ssid) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        channel = Int(st.channel)
        rssi = Int(st.rssi)
        antenna = st.antenna == 2 ? 2 : 1

        if st.state != lastState {
            if st.state == 5 {
                connectedSince = Date()
                log("Connected to \(ssid) (channel \(channel)).")
            } else if lastState == 5 {
                connectedSince = nil
                log("Disconnected from the network.", .warning)
            }
            lastState = st.state
        }
        switch st.state {
        case 5: phase = .connected
        case 2, 3, 4: phase = .connecting
        case 1: phase = .scanning
        default: phase = isScanning ? .scanning : .disconnected
        }

        var diagnostics = RTL8723BEDiag()
        if rtl_get_diag(conn, &diagnostics) == 0 { diag = diagnostics }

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
        var rx: UInt64 = 0, tx: UInt64 = 0
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard String(cString: ifa.ifa_name) == interfaceName, let sa = ifa.ifa_addr else { continue }
            if sa.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                address = String(cString: host)
            } else if sa.pointee.sa_family == UInt8(AF_LINK), let data = ifa.ifa_data {
                let stats = data.assumingMemoryBound(to: if_data.self).pointee
                rx = UInt64(stats.ifi_ibytes)
                tx = UInt64(stats.ifi_obytes)
            }
        }
        ipAddress = address
        // macOS 26 leaves if_data input counters at zero for IOKit Ethernet drivers;
        // the driver's own counters (diagnostics v3+) are authoritative when present.
        if let d = diag, d.version >= 3 {
            rx = d.rx_bytes
            tx = d.tx_bytes
        }
        let now = Date()
        if let last = lastCounters, rx >= last.rx, tx >= last.tx {
            let dt = max(now.timeIntervalSince(last.at), 0.1)
            throughput.receiveBitsPerSecond = Double(rx - last.rx) * 8 / dt
            throughput.transmitBitsPerSecond = Double(tx - last.tx) * 8 / dt
        }
        throughput.totalReceived = rx
        throughput.totalSent = tx
        lastCounters = (rx, tx, now)
    }

    private func loadDriverVersion() async {
        let output = await Self.run("/usr/bin/kmutil", ["showloaded", "--list-only", "--bundle-identifier",
                                                         "com.rtl8723be.macos.wifi"])
        if let range = output.range(of: #"\(([0-9.]+)\)"#, options: .regularExpression) {
            driverVersion = String(output[range].dropFirst().dropLast())
        }
    }

    // MARK: - Actions

    func scan() async {
        guard driverLoaded, !isScanning else { return }
        isScanning = true
        phase = .scanning
        log("Scanning 2.4 GHz channels 1–13…")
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
            log("Found \(networks.count) network\(networks.count == 1 ? "" : "s").")
        } else {
            log("Scan failed (IOReturn 0x\(String(UInt32(bitPattern: result.0), radix: 16))).", .error)
        }
        refresh()
    }

    func join(_ network: WiFiNetwork, password: String, savePassword: Bool = true) async {
        isBusy = true
        defer { isBusy = false }
        log("Joining \(network.displayName) (\(network.bssid), channel \(network.channel))…")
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
            log("Join failed: \(alertMessage ?? "")", .error)
            return
        }
        // The 802.11 exchange and WPA2 handshake complete asynchronously in the driver.
        for _ in 0..<30 {
            try? await Task.sleep(for: .milliseconds(500))
            refresh()
            if phase == .connected {
                // Save password to keychain on successful connection
                if savePassword {
                    do {
                        try keychain.savePassword(ssid: network.ssid, bssid: network.bssid, password: password)
                        log("Saved password for \(network.displayName) to keychain.")
                    } catch {
                        log("Failed to save password to keychain: \(error)", .warning)
                    }
                }
                return
            }
            if phase == .disconnected { break }
        }
        if phase != .connected {
            alertMessage = "Could not join \(network.displayName). Check the password and that the network is in range."
            log("Join timed out or was rejected.", .error)
        }
    }

    /// Attempts to auto-reconnect to saved networks from the keychain.
    /// Scans first, then tries each saved network that is in range.
    func autoReconnect() async {
        guard driverLoaded else { return }
        log("Attempting auto-reconnect…")
        await scan()
        let saved = keychain.allSavedNetworks()
        for (ssid, bssid) in saved {
            guard let network = networks.first(where: { $0.ssid == ssid && $0.bssid == bssid }),
                  let password = keychain.getPassword(ssid: ssid, bssid: bssid) else { continue }
            log("Auto-reconnecting to \(ssid)…")
            await join(network, password: password, savePassword: false)
            if phase == .connected { return }
        }
        log("Auto-reconnect: no saved networks in range or all failed.")
    }

    /// Forgets a network: disconnects if currently connected, removes password from keychain.
    func forgetNetwork(_ network: WiFiNetwork) async {
        if phase == .connected && network.bssid == bssid {
            await disconnect()
        }
        do {
            try keychain.deletePassword(ssid: network.ssid, bssid: network.bssid)
            log("Forgot network \(network.displayName).")
        } catch {
            log("Failed to forget network: \(error)", .error)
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

    func setAntenna(_ value: Int) {
        var conn: io_connect_t = 0
        guard rtl_open_client(&conn) == 0 else { return }
        defer { rtl_close_client(conn) }
        if rtl_set_antenna(conn, UInt8(value)) == 0 {
            antenna = value
            log("Wi-Fi antenna set to \(value == 2 ? "AUX (S0)" : "MAIN (S1)").")
        }
    }

    /// Asks for an administrator password and loads the driver (installed copy first).
    func loadDriver() async {
        guard let resources = Bundle.main.resourcePath else { return }
        isBusy = true
        defer { isBusy = false }
        let helper = (resources as NSString).appendingPathComponent("load_test_kext.sh")
        let kext = (resources as NSString).appendingPathComponent("RTL8723BEWiFi.kext")
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'" }
        let command = "/bin/bash \(q(helper)) \(q(kext))"
        let source = "do shell script \"\(command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        log("Loading the driver (administrator password required)…")
        let message: String? = await Task.detached {
            var error: NSDictionary?
            let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
            if let error { return error[NSAppleScript.errorMessage] as? String ?? "Load failed." }
            return result?.stringValue
        }.value
        if let message, !message.isEmpty {
            let failed = message.contains("not approved") || message.contains("disabled") || message.contains("Could not")
            log(message, failed ? .warning : .info)
            if message.contains("not approved") {
                alertMessage = "macOS needs your approval: open System Settings › Privacy & Security, allow the RTL8723BE driver, then restart."
            }
        }
        try? await Task.sleep(for: .seconds(2))
        refreshEnvironment()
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
                let phyMode = PhyMode(rawValue: ap.phy_mode) ?? .unknown
                return WiFiNetwork(ssid: ssid, bssid: Self.mac(ap.bssid), bssidBytes: b,
                                   channel: Int(ap.channel), rssi: Int(ap.rssi), secured: ap.is_wpa2 != 0,
                                   phyMode: phyMode, mcsOrRate: ap.mcs_or_rate)
            }
            .sorted { $0.rssi > $1.rssi }
        }
    }

    nonisolated static func mac(_ m: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)) -> String {
        String(format: "%02x:%02x:%02x:%02x:%02x:%02x", m.0, m.1, m.2, m.3, m.4, m.5)
    }

    nonisolated private static func run(_ path: String, _ args: [String]) async -> String {
        await Task.detached {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: path)
            task.arguments = args
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = Pipe()
            guard (try? task.run()) != nil else { return "" }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }.value
    }
}