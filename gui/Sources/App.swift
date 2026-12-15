// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Issen Software Group

import AppKit
import SwiftUI

@main
struct RTL8723BEWiFiApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("RTL8723BE Wi-Fi", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 520, minHeight: 380)
        }
        .defaultSize(width: 680, height: 460)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About RTL8723BE Wi-Fi") { Vendor.showAboutPanel() }
            }
            CommandGroup(after: .newItem) {
                Button("Scan for Networks") { Task { await model.scan() } }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!model.driverLoaded || model.isScanning)
            }
        }
    }
}