// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Issen Software Group

import SwiftUI

/// Nearby networks from the last scan; click one to join.
struct NetworksCard: View {
    @ObservedObject var model: AppModel
    @State private var joinTarget: WiFiNetwork?
    @State private var showJoinPanel = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nearby networks").font(.headline)

            if model.networks.isEmpty {
                VStack(spacing: 8) {
                    Text(model.isScanning ? "Scanning…" : "No networks found")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Scan") { Task { await model.scan() } }
                        .disabled(model.isScanning)
                }
                .frame(maxWidth: .infinity).padding()
            } else {
                List(model.networks) { network in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(network.displayName).font(.body.weight(.medium))
                            Text("\(network.signalBars) Ch \(network.channel) · \(network.rssi) dBm")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.phase == .connected && network.bssid == model.bssid {
                            Text("Connected").font(.caption).foregroundStyle(.green)
                        } else {
                            Button("Join") { joinTarget = network; showJoinPanel = true }
                                .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding()
        .sheet(isPresented: $showJoinPanel) {
            if let network = joinTarget {
                JoinPanel(network: network, model: model, isPresented: $showJoinPanel)
            }
        }
        .alert("Connection", isPresented: Binding(get: { model.alertMessage != nil }, set: { if !$0 { model.alertMessage = nil } })) {
            Button("OK") { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }
}

struct JoinPanel: View {
    let network: WiFiNetwork
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    @State private var password = ""

    var body: some View {
        VStack(spacing: 16) {
            Text("Join \(network.displayName)").font(.headline)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)

            HStack {
                Button("Cancel") { isPresented = false }
                Spacer()
                Button("Join") {
                    Task {
                        await model.join(network, password: password)
                        isPresented = false
                    }
                }
                .disabled(password.isEmpty || model.isBusy)
            }
        }
        .padding().frame(width: 300)
    }
}