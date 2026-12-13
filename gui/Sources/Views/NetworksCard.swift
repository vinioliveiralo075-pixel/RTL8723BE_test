// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Issen Software Group

import SwiftUI

/// Nearby networks from the last scan; click one to join.
struct NetworksCard: View {
    @ObservedObject var model: AppModel
    @State private var joinTarget: WiFiNetwork?
    @State private var showJoinPanel = false
    @State private var forgetTarget: WiFiNetwork?

    var body: some View {
        Card(title: "Nearby networks", systemImage: "wifi",
             accessory: AnyView(accessory)) {
            if model.networks.isEmpty {
                empty
            } else {
                VStack(spacing: 0) {
                    ForEach(model.networks) { network in
                        NetworkRow(network: network,
                                   model: model,
                                   isCurrent: model.phase == .connected && network.bssid == model.bssid,
                                   onJoin: { joinTarget = network; showJoinPanel = true },
                                   onForget: { forgetTarget = network },
                                   onDisconnect: { Task { await model.disconnect() } })
                        if network.id != model.networks.last?.id {
                            Divider().padding(.leading, 40)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showJoinPanel) {
            if let network = joinTarget {
                JoinPanelPresenter(network: network, model: model,
                                   isPresented: $showJoinPanel,
                                   onJoin: { password, savePassword in
                    Task { await model.join(network, password: password, savePassword: savePassword) }
                },
                                   onForget: {
                    Task { await model.forgetNetwork(network) }
                })
            }
        }
        .alert("Forget \"\(forgetTarget?.displayName ?? "")\"?",
               isPresented: Binding(get: { forgetTarget != nil }, set: { if !$0 { forgetTarget = nil } })) {
            Button("Cancel", role: .cancel) { forgetTarget = nil }
            Button("Forget", role: .destructive) {
                if let network = forgetTarget {
                    Task { await model.forgetNetwork(network) }
                }
                forgetTarget = nil
            }
        } message: {
            Text("This will remove the saved password from Keychain. You'll need to enter it again to reconnect.")
        }
    }

    private var accessory: some View {
        HStack(spacing: Design.Spacing.small) {
            if let last = model.lastScan {
                Text("Updated \(last.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Button {
                Task { await model.scan() }
            } label: {
                if model.isScanning {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .disabled(model.isScanning)
            .help("Scan again")
        }
    }

    private var empty: some View {
        VStack(spacing: Design.Spacing.small) {
            Image(systemName: model.isScanning ? "antenna.radiowaves.left.and.right" : "wifi.exclamationmark")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
                // .symbolEffect(.variableColor.iterative, isActive: ...) is macOS 14+ only
                .ifAvailable(macOS 14.0) { view in
                    view.symbolEffect(.variableColor.iterative, isActive: model.isScanning)
                }
            Text(model.isScanning ? "Scanning…" : "No networks yet")
                .font(.title3.weight(.semibold))
            Text("The first scan also picks the antenna that hears best (about 3 seconds).")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if !model.isScanning {
                Button("Scan") { Task { await model.scan() } }
                    .primaryActionButtonStyle()
                    .padding(.top, Design.Spacing.tight)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Design.Spacing.large)
    }
}

private struct NetworkRow: View {
    let network: WiFiNetwork
    @ObservedObject var model: AppModel
    let isCurrent: Bool
    let onJoin: () -> Void
    let onForget: () -> Void
    let onDisconnect: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Design.Spacing.small) {
            // Dynamic variable-value Wi-Fi icon for signal strength
            // variableValue is macOS 14+ only; fallback to static symbols on macOS 13
            if #available(macOS 14.0, *) {
                Image(systemName: "wifi", variableValue: network.signalLevel)
                    .font(.title3)
                    .foregroundStyle(isCurrent ? Color.green : Color.accentColor)
                    .frame(width: 28)
            } else {
                Image(systemName: staticWifiSymbol(for: network.rssi))
                    .font(.title3)
                    .foregroundStyle(isCurrent ? Color.green : Color.accentColor)
                    .frame(width: 28)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(network.displayName)
                        .font(.body.weight(isCurrent ? .semibold : .regular))
                    if network.secured {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    // PHY mode badge
                    phyModeBadge(network.phyMode, rate: network.mcsOrRate)
                }
                Text("Channel \(network.channel) · \(network.rssi) dBm · \(network.bssid)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isCurrent {
                StatusBadge(text: "Connected", color: .green)
                Button("Disconnect", action: onDisconnect)
                    .secondaryActionButtonStyle()
                    .controlSize(.small)
            } else if hovering {
                Button("Join", action: onJoin)
                    .secondaryActionButtonStyle()
                    .controlSize(.small)
                    .disabled(!network.secured)
                    .help(network.secured ? "" : "Only WPA2-PSK networks are supported")
                // Forget button for saved networks
                if modelHasSavedPassword(network) {
                    Button(action: onForget) {
                        Image(systemName: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                    .help("Forget network")
                }
            }
        }
        .padding(.vertical, Design.Spacing.tight)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { if !isCurrent && network.secured { onJoin() } }
    }

    private func modelHasSavedPassword(_ network: WiFiNetwork) -> Bool {
        KeychainManager.shared.hasPassword(ssid: network.ssid, bssid: network.bssid)
    }

    /// Static Wi-Fi symbol fallback for macOS 13 (no variableValue support)
    private func staticWifiSymbol(for rssi: Int) -> String {
        switch rssi {
        case (-55)...: return "wifi"
        case (-67)...: return "wifi.exclamationmark"
        case (-78)...: return "wifi.slash"
        default: return "wifi.slash"
        }
    }

    private func phyModeBadge(_ mode: PhyMode, rate: UInt8) -> some View {
        let text: String
        let color: Color
        switch mode {
        case .cck:
            let rates = [0: "1", 1: "2", 2: "5.5", 3: "11"]
            text = "b \(rates[Int(rate)] ?? "\(rate)")"
            color = .orange
        case .ofdm:
            let rates = [6: "6", 9: "9", 12: "12", 18: "18", 24: "24", 36: "36", 48: "48", 54: "54"]
            text = "g \(rates[Int(rate)] ?? "\(rate)")"
            color = .blue
        case .ht20:
            text = "n MCS\(rate)"
            color = .purple
        case .unknown:
            text = "? \(rate)"
            color = .secondary
        }
        return Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color, in: Capsule())
    }
}