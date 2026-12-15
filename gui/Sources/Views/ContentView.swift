// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Issen Software Group

import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            // Status bar
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(model.phase == .connected ? Color.green : (model.phase == .scanning ? Color.orange : Color.gray))
                            .frame(width: 8, height: 8)
                        Text(model.phase == .connected ? model.ssid : model.phase.label)
                            .font(.headline)
                    }
                    if model.phase == .connected {
                        Text("IP: \(model.ipAddress.isEmpty ? "Self-assigned" : model.ipAddress)  |  MAC: \(model.macAddress)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()

                if model.phase == .connected {
                    Button("Disconnect") { Task { await model.disconnect() } }
                        .tint(.red)
                } else {
                    Button(model.isScanning ? "Scanning..." : "Scan") { Task { await model.scan() } }
                        .disabled(!model.driverLoaded || model.isScanning)
                }
            }
            .padding()
            .background(Color(NSColor.controlBackgroundColor))

            Divider()

            // Networks View
            NetworksCard(model: model)
        }
        .frame(minWidth: 500, minHeight: 360)
    }
}