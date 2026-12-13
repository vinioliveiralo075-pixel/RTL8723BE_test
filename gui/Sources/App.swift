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
                .frame(minWidth: Design.Window.minWidth, minHeight: Design.Window.minHeight)
        }
        .defaultSize(width: Design.Window.defaultWidth, height: Design.Window.defaultHeight)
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

        MenuBarExtra {
            MenuBarPanel(model: model)
        } label: {
            // Dynamic variable-value Wi-Fi icon for menu bar (matches connected state)
            // variableValue is macOS 14+ only; fallback to static symbols on macOS 13
            if model.phase == .connected {
                if #available(macOS 14.0, *) {
                    Image(systemName: "wifi", variableValue: signalLevelForMenuBar(model.rssi))
                        .foregroundStyle(Design.accent(for: model.phase))
                        .symbolRenderingMode(.hierarchical)
                } else {
                    Image(systemName: staticWifiSymbol(for: model.rssi))
                        .foregroundStyle(Design.accent(for: model.phase))
                        .symbolRenderingMode(.hierarchical)
                }
            } else {
                Image(systemName: Design.statusSymbol(for: model.phase))
                    .foregroundStyle(Design.accent(for: model.phase))
                    .symbolRenderingMode(.hierarchical)
                    // .symbolEffect(.variableColor.iterative, isActive: ...) is macOS 14+ only
                    .ifAvailable(macOS 14.0) { view in
                        view.symbolEffect(.variableColor.iterative, isActive: model.phase == .scanning || model.phase == .connecting)
                    }
            }
        }
        .menuBarExtraStyle(.window)
    }
}

/// Signal level for the menu bar icon (0.0 to 1.0) based on RSSI.
private func signalLevelForMenuBar(_ rssi: Int) -> Double {
    switch rssi {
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

/// Brings the main window forward (also used from the menu bar panel).
@MainActor
func presentMainWindow(_ openWindow: OpenWindowAction) {
    NSApp.activate()
    openWindow(id: "main")
}