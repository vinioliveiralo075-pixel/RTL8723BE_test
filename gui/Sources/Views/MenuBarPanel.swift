// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Issen Software Group
// Adapted from TetherKitNext (Issen Software Group) / TetherKit (c) 2026 TetherKit contributors.

import AppKit
import SwiftUI

/// The small panel behind the menu bar icon: status at a glance plus quick actions.
struct MenuBarPanel: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.small) {
            HStack(spacing: Design.Spacing.tight) {
                // Dynamic variable-value Wi-Fi icon for connected state
                // variableValue is macOS 14+ only; fallback to static symbols on macOS 13
                if model.phase == .connected {
                    if #available(macOS 14.0, *) {
                        Image(systemName: "wifi", variableValue: signalLevelForMenuBar)
                            .font(.title2)
                            .foregroundStyle(Design.accent(for: model.phase))
                            .symbolRenderingMode(.hierarchical)
                            .frame(width: 22)
                    } else {
                        Image(systemName: staticWifiSymbol(for: model.rssi))
                            .font(.title2)
                            .foregroundStyle(Design.accent(for: model.phase))
                            .symbolRenderingMode(.hierarchical)
                            .frame(width: 22)
                    }
                } else {
                    Image(systemName: Design.statusSymbol(for: model.phase))
                        .font(.title2)
                        .foregroundStyle(Design.accent(for: model.phase))
                        .symbolRenderingMode(.hierarchical)
                        .frame(width: 22)
                        // .symbolEffect(.variableColor.iterative, isActive: ...) is macOS 14+ only
                        .ifAvailable(macOS 14.0) { view in
                            view.symbolEffect(.variableColor.iterative, isActive: model.phase == .scanning || model.phase == .connecting)
                        }
                }
                Text(model.phase == .connected ? model.ssid : model.phase.label)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if let duration = model.connectedDuration {
                    Text(Format.duration(duration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if model.phase == .connected {
                // PHY mode badge
                HStack(spacing: 6) {
                    phyModeBadge(mode: model.connectedPhyMode, rate: model.connectedMcsOrRate)
                    Spacer()
                }
                speedRow("arrow.down", "Down", model.throughput.receiveBitsPerSecond, .blue)
                speedRow("arrow.up", "Up", model.throughput.transmitBitsPerSecond, .purple)
                Text("\(model.interfaceName) · \(model.ipAddress.isEmpty ? "no IP yet" : model.ipAddress)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            } else if !model.networks.isEmpty {
                Text("\(model.networks.count) networks nearby")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()
            PrimaryActionButton(model: model)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
            HStack {
                Button("Open RTL8723BE Wi-Fi") {
                    dismiss()
                    presentMainWindow(openWindow)
                }
                .secondaryActionButtonStyle()
                .controlSize(.small)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .controlSize(.small)
            }
        }
        .padding(Design.Spacing.medium)
        .frame(width: 280)
    }

    /// Signal level for the menu bar icon (0.0 to 1.0) based on RSSI.
    private var signalLevelForMenuBar: Double {
        switch model.rssi {
        case (-55)...: return 1.0
        case (-67)...: return 0.7
        case (-78)...: return 0.4
        default: return 0.15
        }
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

    private func phyModeBadge(mode: PhyMode, rate: UInt8) -> some View {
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

    private func speedRow(_ symbol: String, _ caption: String, _ bps: Double, _ tint: Color) -> some View {
        HStack(spacing: Design.Spacing.small) {
            Image(systemName: symbol).font(.caption).foregroundStyle(tint).frame(width: 14)
            Text(caption).font(.callout).foregroundStyle(.secondary)
            Spacer()
            Text(Format.bitrate(bps)).font(.callout.monospacedDigit()).foregroundStyle(tint)
        }
    }
}