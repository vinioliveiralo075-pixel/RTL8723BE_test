// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Issen Software Group

import AppKit
import SwiftUI

/// A modern NSPanel-based password entry dialog for joining Wi-Fi networks.
/// Replaces the old JoinSheet with a native panel that supports keychain integration,
/// auto-reconnect, and forget network functionality.
/// Compatible with macOS Ventura (13) and Sonoma (14)+.
final class JoinPanel: NSPanel {
    private let network: WiFiNetwork
    private let model: AppModel
    private var onJoin: (String, Bool) -> Void
    private var onForget: () -> Void
    private var onCancel: () -> Void

    private var passwordField: NSSecureTextField!
    private var showPasswordButton: NSButton!
    private var savePasswordCheckbox: NSButton!
    private var autoReconnectCheckbox: NSButton!
    private var forgetButton: NSButton!
    private var joinButton: NSButton!
    private var cancelButton: NSButton!
    private var keychainStatusLabel: NSTextField!

    private var hasSavedPassword: Bool = false

    init(network: WiFiNetwork, model: AppModel, onJoin: @escaping (String, Bool) -> Void, onForget: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.network = network
        self.model = model
        self.onJoin = onJoin
        self.onForget = onForget
        self.onCancel = onCancel

        // Configure panel - modern appearance, no HUD style
        let contentRect = NSRect(x: 0, y: 0, width: 420, height: 320)
        super.init(contentRect: contentRect,
                   styleMask: [.titled, .closable, .fullSizeContentView],
                   backing: .buffered,
                   defer: false)

        isFloatingPanel = true
        level = .floating
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovableByWindowBackground = true
        standardWindowButton(.closeButton)?.isHidden = false
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        animationBehavior = .documentWindow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        // Center on screen
        center()

        setupUI()
        checkSavedPassword()
    }

    private func setupUI() {
        let contentView = NSView(frame: contentRect)
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        contentView.layer?.cornerRadius = 18
        contentView.layer?.masksToBounds = true

        // Vibrant background for modern look
        let visualEffect = NSVisualEffectView(frame: contentRect)
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 18
        visualEffect.layer?.masksToBounds = true
        contentView.addSubview(visualEffect)

        let stackView = NSStackView()
        stackView.orientation = .vertical
        stackView.alignment = .centerX
        stackView.spacing = 16
        stackView.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: contentView.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])

        // Header: Wi-Fi icon + network name
        let headerStack = NSStackView()
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 12

        let wifiIcon = NSImageView()
        let signalLevel = network.signalLevel
        if #available(macOS 14.0, *) {
            wifiIcon.image = NSImage(systemSymbolName: "wifi", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 36, weight: .light))?
                .withVariableValue(signalLevel)
        } else {
            wifiIcon.image = NSImage(systemSymbolName: "wifi", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 36, weight: .light))
        }
        wifiIcon.contentTintColor = .controlAccentColor
        headerStack.addArrangedSubview(wifiIcon)

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let titleLabel = NSTextField(labelWithString: "Join \"\(network.displayName)\"")
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = .labelColor
        textStack.addArrangedSubview(titleLabel)

        let detailLabel = NSTextField(labelWithString: "WPA2 Personal  •  Channel \(network.channel)  •  \(network.phyMode.fullLabel)")
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        textStack.addArrangedSubview(detailLabel)

        headerStack.addArrangedSubview(textStack)
        stackView.addArrangedSubview(headerStack)

        // PHY mode badge row
        let phyBadgeView = makePhyBadge()
        stackView.addArrangedSubview(phyBadgeView)

        // Password field with show/hide toggle
        let passwordStack = NSStackView()
        passwordStack.orientation = .horizontal
        passwordStack.alignment = .centerY
        passwordStack.spacing = 8

        let passwordLabel = NSTextField(labelWithString: "Password")
        passwordLabel.font = .systemFont(ofSize: 13, weight: .medium)
        passwordLabel.setContentHuggingPriority(.required, for: .horizontal)
        passwordStack.addArrangedSubview(passwordLabel)

        passwordField = NSSecureTextField()
        passwordField.placeholderString = "Enter WPA2 passphrase (8-63 chars)"
        passwordField.font = .systemFont(ofSize: 13)
        passwordField.focusRingType = .exterior
        passwordField.translatesAutoresizingMaskIntoConstraints = false
        passwordField.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        passwordStack.addArrangedSubview(passwordField)

        showPasswordButton = NSButton(title: "Show", target: self, action: #selector(toggleShowPassword))
        showPasswordButton.bezelStyle = .texturedRounded
        showPasswordButton.controlSize = .small
        showPasswordButton.setContentHuggingPriority(.required, for: .horizontal)
        passwordStack.addArrangedSubview(showPasswordButton)

        stackView.addArrangedSubview(passwordStack)

        // Keychain status / saved password indicator
        keychainStatusLabel = NSTextField(labelWithString: "")
        keychainStatusLabel.font = .systemFont(ofSize: 11)
        keychainStatusLabel.textColor = .secondaryLabelColor
        keychainStatusLabel.isHidden = true
        stackView.addArrangedSubview(keychainStatusLabel)

        // Checkboxes: Save password, Auto-reconnect
        let checkboxStack = NSStackView()
        checkboxStack.orientation = .horizontal
        checkboxStack.alignment = .leading
        checkboxStack.spacing = 20

        savePasswordCheckbox = NSButton(checkboxWithTitle: "Save password in Keychain", target: nil, action: nil)
        savePasswordCheckbox.font = .systemFont(ofSize: 12)
        savePasswordCheckbox.state = .on
        checkboxStack.addArrangedSubview(savePasswordCheckbox)

        autoReconnectCheckbox = NSButton(checkboxWithTitle: "Auto-reconnect to this network", target: nil, action: nil)
        autoReconnectCheckbox.font = .systemFont(ofSize: 12)
        autoReconnectCheckbox.state = .on
        checkboxStack.addArrangedSubview(autoReconnectCheckbox)

        stackView.addArrangedSubview(checkboxStack)

        // Divider
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.widthAnchor.constraint(equalTo: stackView.widthAnchor).isActive = true
        stackView.addArrangedSubview(divider)

        // Buttons: Forget, Cancel, Join
        let buttonStack = NSStackView()
        buttonStack.orientation = .horizontal
        buttonStack.alignment = .centerY
        buttonStack.spacing = 10
        buttonStack.distribution = .equalSpacing

        forgetButton = NSButton(title: "Forget Network", target: self, action: #selector(forgetClicked))
        forgetButton.bezelStyle = .texturedRounded
        forgetButton.controlSize = .regular
        forgetButton.contentTintColor = .systemRed
        forgetButton.isHidden = !hasSavedPassword
        buttonStack.addArrangedSubview(forgetButton)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        buttonStack.addArrangedSubview(spacer)

        cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelClicked))
        cancelButton.bezelStyle = .texturedRounded
        cancelButton.controlSize = .regular
        cancelButton.keyEquivalent = "\u{1b}" // Escape
        buttonStack.addArrangedSubview(cancelButton)

        joinButton = NSButton(title: "Join", target: self, action: #selector(joinClicked))
        joinButton.bezelStyle = .texturedRounded
        joinButton.controlSize = .regular
        joinButton.keyEquivalent = "\r" // Return
        if #available(macOS 14.0, *) {
            joinButton.controlTint = .blueControlTint
        }
        joinButton.isEnabled = false
        buttonStack.addArrangedSubview(joinButton)

        stackView.addArrangedSubview(buttonStack)

        self.contentView = contentView

        // Monitor password field for enabling join button
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(passwordChanged),
                                               name: NSText.didChangeNotification,
                                               object: passwordField)
    }

    private func makePhyBadge() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.heightAnchor.constraint(equalToConstant: 28).isActive = true

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        // PHY mode badge
        let badgeLabel = NSTextField(labelWithString: network.phyBadge)
        badgeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        badgeLabel.textColor = .white
        badgeLabel.backgroundColor = phyModeColor(network.phyMode)
        badgeLabel.drawsBackground = true
        badgeLabel.isBezeled = false
        badgeLabel.alignment = .center
        badgeLabel.layer?.cornerRadius = 4
        badgeLabel.layer?.masksToBounds = true
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
        stack.addArrangedSubview(badgeLabel)

        // RSSI indicator
        let rssiLabel = NSTextField(labelWithString: "\(network.rssi) dBm")
        rssiLabel.font = .systemFont(ofSize: 11, weight: .medium)
        rssiLabel.textColor = rssiColor(network.rssi)
        stack.addArrangedSubview(rssiLabel)

        return container
    }

    private func phyModeColor(_ mode: PhyMode) -> NSColor {
        switch mode {
        case .cck: return NSColor.systemOrange
        case .ofdm: return NSColor.systemBlue
        case .ht20: return NSColor.systemPurple
        case .unknown: return NSColor.systemGray
        }
    }

    private func rssiColor(_ rssi: Int) -> NSColor {
        switch rssi {
        case (-55)...: return NSColor.systemGreen
        case (-67)...: return NSColor.systemYellow
        case (-78)...: return NSColor.systemOrange
        default: return NSColor.systemRed
        }
    }

    private func checkSavedPassword() {
        let keychain = KeychainManager.shared
        hasSavedPassword = keychain.hasPassword(ssid: network.ssid, bssid: network.bssid)

        if hasSavedPassword {
            if let savedPassword = keychain.getPassword(ssid: network.ssid, bssid: network.bssid) {
                passwordField.stringValue = savedPassword
                passwordChanged()
            }
            keychainStatusLabel.stringValue = "✓ Password saved in Keychain"
            keychainStatusLabel.textColor = NSColor.systemGreen
            keychainStatusLabel.isHidden = false
            forgetButton.isHidden = false
            savePasswordCheckbox.state = .on
            autoReconnectCheckbox.state = .on
        } else {
            keychainStatusLabel.stringValue = "No saved password for this network"
            keychainStatusLabel.textColor = NSColor.secondaryLabelColor
            keychainStatusLabel.isHidden = false
            forgetButton.isHidden = true
        }
    }

    @objc private func passwordChanged() {
        let isValid = passwordField.stringValue.count >= 8 && passwordField.stringValue.count <= 63
        joinButton.isEnabled = isValid
    }

    @objc private func toggleShowPassword() {
        if passwordField is NSSecureTextField {
            let plainField = NSTextField()
            plainField.stringValue = passwordField.stringValue
            plainField.placeholderString = passwordField.placeholderString
            plainField.font = passwordField.font
            plainField.focusRingType = passwordField.focusRingType
            plainField.translatesAutoresizingMaskIntoConstraints = false
            plainField.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
            plainField.delegate = passwordField.delegate

            // Replace in the view hierarchy
            if let parent = passwordField.superview as? NSStackView,
               let index = parent.arrangedSubviews.firstIndex(of: passwordField) {
                parent.removeArrangedSubview(passwordField)
                parent.insertArrangedSubview(plainField, at: index)
                passwordField = plainField
                showPasswordButton.title = "Hide"
            }
        } else {
            let secureField = NSSecureTextField()
            secureField.stringValue = passwordField.stringValue
            secureField.placeholderString = passwordField.placeholderString
            secureField.font = passwordField.font
            secureField.focusRingType = passwordField.focusRingType
            secureField.translatesAutoresizingMaskIntoConstraints = false
            secureField.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true

            if let parent = passwordField.superview as? NSStackView,
               let index = parent.arrangedSubviews.firstIndex(of: passwordField) {
                parent.removeArrangedSubview(passwordField)
                parent.insertArrangedSubview(secureField, at: index)
                passwordField = secureField
                showPasswordButton.title = "Show"
            }
        }

        // Re-add observer
        NotificationCenter.default.removeObserver(self, name: NSText.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #objc(passwordChanged),
                                               name: NSText.didChangeNotification,
                                               object: passwordField)
        passwordChanged()
    }

    @objc private func joinClicked() {
        let password = passwordField.stringValue
        let savePassword = savePasswordCheckbox.state == .on
        onJoin(password, savePassword)
        close()
    }

    @objc private func cancelClicked() {
        onCancel()
        close()
    }

    @objc private func forgetClicked() {
        onForget()
        close()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Presents the panel modally centered on the main window.
    func present() {
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }
}

/// SwiftUI wrapper for presenting JoinPanel from SwiftUI views.
struct JoinPanelPresenter: View {
    let network: WiFiNetwork
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    let onJoin: (String, Bool) -> Void
    let onForget: () -> Void

    var body: some View {
        EmptyView()
            .onChange(of: isPresented) { oldValue, newValue in
                if #available(macOS 14.0, *) {
                    // Two-parameter form available in macOS 14+
                    _ = oldValue; _ = newValue
                } else {
                    // Single-parameter form in macOS 13
                    _ = newValue
                }
                if newValue {
                    presentPanel()
                }
            }
    }

    private func presentPanel() {
        let panel = JoinPanel(network: network, model: model,
                              onJoin: { password, savePassword in
            onJoin(password, savePassword)
            isPresented = false
        },
                              onForget: {
            onForget()
            isPresented = false
        },
                              onCancel: {
            isPresented = false
        })
        panel.present()
    }
}