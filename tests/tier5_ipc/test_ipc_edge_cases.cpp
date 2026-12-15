// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Issen Software Group

#include "../mock/test_framework.hpp"
#include "../mock/mock_pci_mmio.hpp"
#include "../mock/mock_dma.hpp"
#include "../mock/simulated_device.hpp"
#include "../mock/mock_packet_injector.hpp"
#include "../../src/RTL8723BE_ipc.h"
#include <cstring>
#include <stddef.h>

using namespace rtl_mock;

// ============================================================================
// Tier 5: IPC Edge Cases & Scan Boundary Tests
// ============================================================================

// Test 1: Scan returns 0 APs (empty results)
REGISTER_TEST(Tier5_IPC_EdgeCases, test_scan_zero_aps) {
    MockPCIMmio mmio;
    MockDMA dma(mmio);
    SimulatedDevice dev(mmio, dma);

    ASSERT_TRUE(dev.hw_power_on());
    ASSERT_TRUE(dev.init_dma_rings(16, 16));

    ASSERT_TRUE(dev.start_scan());
    ASSERT_EQ(dev.get_state(), WIFI_SCANNING);

    // No beacons injected - scan results should be empty
    const auto& results = dev.get_scan_results();
    ASSERT_EQ(results.size(), 0);

    // Second scan without results should also work
    ASSERT_TRUE(dev.start_scan());
    ASSERT_EQ(dev.get_scan_results().size(), 0);
}

// Test 2: Scan hits exactly MAX_SCAN_APS (32) - no overflow
REGISTER_TEST(Tier5_IPC_EdgeCases, test_scan_max_aps_no_overflow) {
    MockPCIMmio mmio;
    MockDMA dma(mmio);
    SimulatedDevice dev(mmio, dma);
    PacketInjector injector(dma);

    ASSERT_TRUE(dev.hw_power_on());
    ASSERT_TRUE(dev.init_dma_rings(32, 32));
    ASSERT_TRUE(dev.start_scan());

    // Inject exactly 32 APs (RTL8723BE_MAX_SCAN_APS)
    for (uint8_t i = 0; i < 32; ++i) {
        uint8_t bssid[6] = {0x00, 0x11, 0x22, 0x33, 0x44, i};
        std::string ssid = "AP_" + std::to_string(i);
        auto beacon = injector.build_beacon(ssid, bssid, 1, -40, true);
        dev.process_inbound_packet(beacon.data(), beacon.size());
    }

    const auto& results = dev.get_scan_results();
    ASSERT_EQ(results.size(), 32);

    // Inject 33rd AP - should NOT overflow, should be ignored or replace
    uint8_t extra_bssid[6] = {0x00, 0x11, 0x22, 0x33, 0x44, 0xFF};
    auto extra_beacon = injector.build_beacon("AP_33", extra_bssid, 1, -40, true);
    dev.process_inbound_packet(extra_beacon.data(), extra_beacon.size());

    const auto& results2 = dev.get_scan_results();
    // Must not exceed 32
    ASSERT_LE(results2.size(), 32);
}

// Test 3: SSID exactly 32 bytes without null terminator
REGISTER_TEST(Tier5_IPC_EdgeCases, test_ssid_32_bytes_no_null) {
    MockPCIMmio mmio;
    MockDMA dma(mmio);
    SimulatedDevice dev(mmio, dma);
    PacketInjector injector(dma);

    ASSERT_TRUE(dev.hw_power_on());
    ASSERT_TRUE(dev.init_dma_rings(16, 16));
    ASSERT_TRUE(dev.start_scan());

    // Create SSID of exactly 32 bytes (max per RTL8723BE_MAX_SSID_LEN)
    std::string ssid_32(32, 'A'); // "AAAAAAAA..." 32 chars

    uint8_t bssid[6] = {0x00, 0x11, 0x22, 0x33, 0x44, 0x55};
    auto beacon = injector.build_beacon(ssid_32, bssid, 1, -40, true);
    dev.process_inbound_packet(beacon.data(), beacon.size());

    const auto& results = dev.get_scan_results();
    ASSERT_EQ(results.size(), 1);
    ASSERT_EQ(results[0].ssid.length(), 32);
    ASSERT_EQ(results[0].ssid, ssid_32);

    // Verify the DiscoveredAP struct can hold it (32 chars + null in C struct)
    // The C struct has char ssid[33] (RTL8723BE_MAX_SSID_LEN + 1)
    // So 32 bytes fits with room for null
}

// Test 4: Double startScan() concurrent call - should be idempotent or return error cleanly
REGISTER_TEST(Tier5_IPC_EdgeCases, test_concurrent_start_scan) {
    MockPCIMmio mmio;
    MockDMA dma(mmio);
    SimulatedDevice dev(mmio, dma);
    PacketInjector injector(dma);

    ASSERT_TRUE(dev.hw_power_on());
    ASSERT_TRUE(dev.init_dma_rings(16, 16));

    // First scan
    ASSERT_TRUE(dev.start_scan());
    ASSERT_EQ(dev.get_state(), WIFI_SCANNING);

    // Inject some APs
    uint8_t bssid[6] = {0x00, 0x11, 0x22, 0x33, 0x44, 0x55};
    auto beacon = injector.build_beacon("TestNet", bssid, 1, -40, true);
    dev.process_inbound_packet(beacon.data(), beacon.size());

    // Second startScan() while already scanning - should reset state cleanly
    ASSERT_TRUE(dev.start_scan());
    ASSERT_EQ(dev.get_state(), WIFI_SCANNING);

    // Previous results should be cleared
    const auto& results = dev.get_scan_results();
    ASSERT_EQ(results.size(), 0);

    // Re-inject and verify new scan works
    dev.process_inbound_packet(beacon.data(), beacon.size());
    const auto& results2 = dev.get_scan_results();
    ASSERT_EQ(results2.size(), 1);
}

// Test 5: Clean state reset on disconnect (GTK/PTK cleared)
REGISTER_TEST(Tier5_IPC_EdgeCases, test_clean_reset_on_disconnect) {
    MockPCIMmio mmio;
    MockDMA dma(mmio);
    SimulatedDevice dev(mmio, dma);
    PacketInjector injector(dma);

    ASSERT_TRUE(dev.hw_power_on());
    ASSERT_TRUE(dev.init_dma_rings(32, 32));

    uint8_t bssid[6] = {0x00, 0x11, 0x22, 0x33, 0x44, 0x55};

    // Full connect to WIFI_CONNECTED
    dev.connect("TestNet", "password123", bssid);
    dev.set_state(WIFI_4WAY_HANDSHAKE);

    uint8_t anonce[32] = {1};
    auto m1 = injector.build_eapol_m1(bssid, dev.get_mac_address(), anonce, 1);
    dev.process_inbound_packet(m1.data(), m1.size());

    uint8_t gtk[16] = {2};
    auto m3 = injector.build_eapol_m3(bssid, dev.get_mac_address(), anonce, 2,
                                     dev.get_kck(), dev.get_kek(), gtk);
    dev.process_inbound_packet(m3.data(), m3.size());

    ASSERT_EQ(dev.get_state(), WIFI_CONNECTED);
    ASSERT_NE(dev.get_gtk()[0], 0); // GTK is set

    // Deauth frame from AP (simulated by process_inbound_packet with subtype 12)
    auto deauth = injector.build_deauth(bssid, dev.get_mac_address(), 2);
    dev.process_inbound_packet(deauth.data(), deauth.size());

    // State must be DISCONNECTED
    ASSERT_EQ(dev.get_state(), WIFI_DISCONNECTED);

    // Keys must be zeroed
    const uint8_t* gtk_ptr = dev.get_gtk();
    bool all_zero = true;
    for (int i = 0; i < 16; ++i) {
        if (gtk_ptr[i] != 0) { all_zero = false; break; }
    }
    ASSERT_TRUE(all_zero);

    const uint8_t* ptk_ptr = dev.get_ptk();
    all_zero = true;
    for (int i = 0; i < 64; ++i) {
        if (ptk_ptr[i] != 0) { all_zero = false; break; }
    }
    ASSERT_TRUE(all_zero);

    // Scan results should be preserved or cleared (both acceptable)
    // But no crash or UB
}

// Test 6: Clean state reset on client close during active scan
REGISTER_TEST(Tier5_IPC_EdgeCases, test_reset_on_client_close_during_scan) {
    MockPCIMmio mmio;
    MockDMA dma(mmio);
    SimulatedDevice dev(mmio, dma);
    PacketInjector injector(dma);

    ASSERT_TRUE(dev.hw_power_on());
    ASSERT_TRUE(dev.init_dma_rings(16, 16));

    // Start scan
    ASSERT_TRUE(dev.start_scan());
    ASSERT_EQ(dev.get_state(), WIFI_SCANNING);

    // Inject beacon
    uint8_t bssid[6] = {0x00, 0x11, 0x22, 0x33, 0x44, 0x55};
    auto beacon = injector.build_beacon("TestNet", bssid, 1, -40, true);
    dev.process_inbound_packet(beacon.data(), beacon.size());
    ASSERT_EQ(dev.get_scan_results().size(), 1);

    // Simulate client close / reset by calling reset()
    dev.reset();

    // State must be DISCONNECTED
    ASSERT_EQ(dev.get_state(), WIFI_DISCONNECTED);

    // Scan results cleared
    ASSERT_EQ(dev.get_scan_results().size(), 0);

    // Keys zeroed
    const uint8_t* gtk_ptr = dev.get_gtk();
    bool all_zero = true;
    for (int i = 0; i < 16; ++i) {
        if (gtk_ptr[i] != 0) { all_zero = false; break; }
    }
    ASSERT_TRUE(all_zero);

    // Can start fresh scan after reset
    ASSERT_TRUE(dev.start_scan());
    ASSERT_EQ(dev.get_state(), WIFI_SCANNING);
}

// Test 7: Clean state reset on client close during connection
REGISTER_TEST(Tier5_IPC_EdgeCases, test_reset_on_client_close_during_connect) {
    MockPCIMmio mmio;
    MockDMA dma(mmio);
    SimulatedDevice dev(mmio, dma);
    PacketInjector injector(dma);

    ASSERT_TRUE(dev.hw_power_on());
    ASSERT_TRUE(dev.init_dma_rings(32, 32));

    uint8_t bssid[6] = {0x00, 0x11, 0x22, 0x33, 0x44, 0x55};
    dev.connect("TestNet", "password123", bssid);
    ASSERT_EQ(dev.get_state(), WIFI_AUTHENTICATING);

    // Simulate client close during authentication
    dev.reset();

    // Clean state
    ASSERT_EQ(dev.get_state(), WIFI_DISCONNECTED);
    ASSERT_EQ(dev.get_scan_results().size(), 0);

    const uint8_t* pmk = dev.get_pmk();
    bool all_zero = true;
    for (int i = 0; i < 32; ++i) {
        if (pmk[i] != 0) { all_zero = false; break; }
    }
    ASSERT_TRUE(all_zero);
}

// Test 8: RTL8723BEStatus struct layout verification
// Size is 88 bytes with natural alignment (padding before uint64_t fields)
REGISTER_TEST(Tier5_IPC_EdgeCases, test_status_struct_padding_alignment) {
    // Verify RTL8723BEStatus layout matches the C definition
    // struct RTL8723BEStatus {
    //     uint32_t state;        // 0-3
    //     uint8_t  mac[6];       // 4-9
    //     uint8_t  bssid[6];     // 10-15
    //     char     ssid[33];     // 16-48
    //     uint8_t  channel;      // 49
    //     int8_t   rssi;         // 50
    //     uint8_t  antenna;      // 51
    //     uint8_t  padding[4];   // 52-55 (implicit alignment padding for uint64_t)
    //     uint64_t tx_packets;   // 56-63
    //     uint64_t rx_packets;   // 64-71
    //     uint64_t tx_errors;    // 72-79
    //     uint64_t rx_errors;    // 80-87
    // }; // Total: 88 bytes (with natural alignment)

    // Offset verification - these must match RTL8723BE_ipc.h static_asserts
    ASSERT_EQ(offsetof(RTL8723BEStatus, state), 0);
    ASSERT_EQ(offsetof(RTL8723BEStatus, mac), 4);
    ASSERT_EQ(offsetof(RTL8723BEStatus, bssid), 10);
    ASSERT_EQ(offsetof(RTL8723BEStatus, ssid), 16);
    ASSERT_EQ(offsetof(RTL8723BEStatus, channel), 49);
    ASSERT_EQ(offsetof(RTL8723BEStatus, rssi), 50);
    ASSERT_EQ(offsetof(RTL8723BEStatus, antenna), 51);

    // uint64_t fields at aligned offsets (56, 64, 72, 80)
    ASSERT_EQ(offsetof(RTL8723BEStatus, tx_packets), 56);
    ASSERT_EQ(offsetof(RTL8723BEStatus, rx_packets), 64);
    ASSERT_EQ(offsetof(RTL8723BEStatus, tx_errors), 72);
    ASSERT_EQ(offsetof(RTL8723BEStatus, rx_errors), 80);

    // Size is 88 bytes with natural alignment (matches static_assert in ipc.h)
    ASSERT_EQ(sizeof(RTL8723BEStatus), 88);
}

// Test 9: RTL8723BEConnectParams struct layout verification
// Size is 105 bytes: 33 + 65 + 6 + 1 (security_type)
REGISTER_TEST(Tier5_IPC_EdgeCases, test_connect_params_struct_layout) {
    // struct RTL8723BEConnectParams {
    //     char    ssid[33];           // 0-32
    //     char    passphrase[65];     // 33-97
    //     uint8_t bssid[6];           // 98-103
    //     uint8_t security_type;      // 104
    // }; // Total: 105 bytes
    ASSERT_EQ(offsetof(RTL8723BEConnectParams, ssid), 0);
    ASSERT_EQ(offsetof(RTL8723BEConnectParams, passphrase), 33);
    ASSERT_EQ(offsetof(RTL8723BEConnectParams, bssid), 98);
    ASSERT_EQ(offsetof(RTL8723BEConnectParams, security_type), 104);
    ASSERT_EQ(sizeof(RTL8723BEConnectParams), 105);
}

// Test 10: RTL8723BEScanResults struct layout verification
// Size is 1604 bytes: 4 + 50*32 (DiscoveredAP is 50 bytes due to natural alignment)
REGISTER_TEST(Tier5_IPC_EdgeCases, test_scan_results_struct_layout) {
    // struct RTL8723BEScanResults {
    //     uint32_t count;                          // 0-3
    //     struct RTL8723BEDiscoveredAP aps[32];    // 4-1603
    // }; // Total: 4 + 50*32 = 1604 bytes

    ASSERT_EQ(offsetof(RTL8723BEScanResults, count), 0);
    ASSERT_EQ(offsetof(RTL8723BEScanResults, aps), 4);
    ASSERT_EQ(sizeof(RTL8723BEScanResults), 4 + 50 * RTL8723BE_MAX_SCAN_APS);
}

// Test 11: RTL8723BEDiscoveredAP struct layout verification
// Size is 50 bytes due to natural alignment (ssid[33] causes struct to grow due to alignment)
REGISTER_TEST(Tier5_IPC_EdgeCases, test_discovered_ap_struct_layout) {
    // struct RTL8723BEDiscoveredAP {
    //     uint8_t  bssid[6];       // 0-5
    //     char     ssid[33];       // 6-38
    //     uint8_t  channel;        // 39
    //     int8_t   rssi;           // 40
    //     uint8_t  is_wpa2;        // 41
    //     uint16_t beacon_interval;// 42-43
    //     uint16_t capabilities;   // 44-45
    //     uint8_t  phy_mode;       // 46
    //     uint8_t  mcs_or_rate;    // 47
    //     uint8_t  reserved[2];    // 48-49
    // }; // Total: 50 bytes

    ASSERT_EQ(offsetof(RTL8723BEDiscoveredAP, bssid), 0);
    ASSERT_EQ(offsetof(RTL8723BEDiscoveredAP, ssid), 6);
    ASSERT_EQ(offsetof(RTL8723BEDiscoveredAP, channel), 39);
    ASSERT_EQ(offsetof(RTL8723BEDiscoveredAP, rssi), 40);
    ASSERT_EQ(offsetof(RTL8723BEDiscoveredAP, is_wpa2), 41);
    ASSERT_EQ(offsetof(RTL8723BEDiscoveredAP, beacon_interval), 42);
    ASSERT_EQ(offsetof(RTL8723BEDiscoveredAP, capabilities), 44);
    ASSERT_EQ(offsetof(RTL8723BEDiscoveredAP, phy_mode), 46);
    ASSERT_EQ(offsetof(RTL8723BEDiscoveredAP, mcs_or_rate), 47);
    ASSERT_EQ(offsetof(RTL8723BEDiscoveredAP, reserved), 48);
    ASSERT_EQ(sizeof(RTL8723BEDiscoveredAP), 50);
}

// Test 12: RTL8723BEDiag struct layout verification (key fields)
// Size is 200 bytes with natural alignment
REGISTER_TEST(Tier5_IPC_EdgeCases, test_diag_struct_layout) {
    // struct RTL8723BEDiag {
    //     uint32_t version;     // 0-3
    //     uint32_t init_stage;  // 4-7
    //     uint32_t fw_version;  // 8-11
    //     uint32_t mcufwdl;     // 12-15
    //     ...
    // }; // Total: 200 bytes

    ASSERT_EQ(offsetof(RTL8723BEDiag, version), 0);
    ASSERT_EQ(offsetof(RTL8723BEDiag, init_stage), 4);
    ASSERT_EQ(offsetof(RTL8723BEDiag, fw_version), 8);
    ASSERT_EQ(offsetof(RTL8723BEDiag, mcufwdl), 12);
    ASSERT_EQ(sizeof(RTL8723BEDiag), 200);
}

// Test 13: Open network connection (no password, no WPA2 handshake)
REGISTER_TEST(Tier5_IPC_EdgeCases, test_open_network_connection) {
    MockPCIMmio mmio;
    MockDMA dma(mmio);
    SimulatedDevice dev(mmio, dma);
    PacketInjector injector(dma);

    ASSERT_TRUE(dev.hw_power_on());
    ASSERT_TRUE(dev.init_dma_rings(32, 32));

    uint8_t bssid[6] = {0x00, 0x11, 0x22, 0x33, 0x44, 0x55};

    // Connect to an open network (SECURITY_TYPE_OPEN, empty passphrase)
    ASSERT_TRUE(dev.connect("OpenNetwork", "", bssid, SECURITY_TYPE_OPEN));

    // Verify state is AUTHENTICATING (auth request sent)
    ASSERT_EQ(dev.get_state(), WIFI_AUTHENTICATING);

    // Verify empty passphrase doesn't cause issues
    ASSERT_TRUE(dev.connect("OpenNetwork2", "", bssid, SECURITY_TYPE_OPEN));
    ASSERT_EQ(dev.get_state(), WIFI_AUTHENTICATING);
}

// Test 14: RTL8723BEDiscoveredAP with security_type union compatibility
REGISTER_TEST(Tier5_IPC_EdgeCases, test_discovered_ap_security_type_union) {
    // Verify that DiscoveredAP can store both is_wpa2 byte and security_type enum
    RTL8723BEDiscoveredAP ap = {};
    memset(ap.bssid, 0xAA, 6);
    memcpy(ap.ssid, "TestNet", 8);
    ap.channel = 6;
    ap.rssi = -50;

    // Test union compatibility - is_wpa2 and security_type are in the same location
    ap.is_wpa2 = 1;
    ASSERT_EQ(ap.security_type, 1);  // Non-zero means WPA/WPA2

    ap.security_type = SECURITY_TYPE_OPEN;
    ASSERT_EQ(ap.is_wpa2, SECURITY_TYPE_OPEN);

    ap.security_type = SECURITY_TYPE_WPA2_PSK;
    ASSERT_EQ(ap.is_wpa2, SECURITY_TYPE_WPA2_PSK);

    // Verify struct size is still 50 bytes
    ASSERT_EQ(sizeof(RTL8723BEDiscoveredAP), 50);
}
