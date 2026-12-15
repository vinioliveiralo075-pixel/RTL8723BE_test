// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Issen Software Group

#ifndef _RTL8723BE_IPC_H_
#define _RTL8723BE_IPC_H_

#include <stdint.h>
#include <stddef.h>

// Compile-time layout verification macros
#if defined(__cplusplus)
#   define RTL8723BE_STATIC_ASSERT(expr, msg) static_assert(expr, msg)
#else
#   define RTL8723BE_STATIC_ASSERT(expr, msg) _Static_assert(expr, msg)
#endif

#define RTL8723BE_MAX_SSID_LEN        32
#define RTL8723BE_MAX_PASSPHRASE_LEN  64
#define RTL8723BE_MAX_SCAN_APS        32

// PHY mode constants (shared between kext and GUI)
#define RTL8723BE_PHY_UNKNOWN 0  // Unknown / not determined
#define RTL8723BE_PHY_CCK     1  // 802.11b (CCK/DSSS)
#define RTL8723BE_PHY_OFDM    2  // 802.11g (OFDM)
#define RTL8723BE_PHY_HT20    3  // 802.11n HT 20MHz

// Security Type enumeration for access point security modes
// These are used in scan results and connect parameters
typedef enum {
    SECURITY_TYPE_OPEN       = 0,  // Open network (no password, no encryption)
    SECURITY_TYPE_WEP        = 1,  // WEP encryption (legacy, not recommended)
    SECURITY_TYPE_WPA_PSK    = 2,  // WPA-PSK (TKIP)
    SECURITY_TYPE_WPA2_PSK   = 3,  // WPA2-PSK (CCMP)
    SECURITY_TYPE_WPA_PSK_MIXED = 4, // WPA/WPA2 mixed mode (negotiates CCMP or TKIP)
    SECURITY_TYPE_WPA3_SAE   = 5,  // WPA3-SAE (transition mode)
    SECURITY_TYPE_OWE        = 6,  // Opportunistic Wireless Encryption (open + encryption)
    SECURITY_TYPE_ENTERPRISE = 7,  // WPA2-Enterprise (802.1X authentication)
    SECURITY_TYPE_UNKNOWN    = 255 // Security type could not be determined
} RTL8723BESecurityType;

// Security Capability flags (from Beacon/Probe Response IEs)
// Used for determining security type from RSN and WPA IEs
#define SECURITY_CAP_OPEN       0x01  // Open system (no encryption)
#define SECURITY_CAP_PRIVACY    0x02  // WEP required (privacy bit set)
#define SECURITY_CAP_WPA_IE_PRESENT 0x04  // WPA IE (Microsoft OUI) present
#define SECURITY_CAP_RSN_IE_PRESENT 0x08  // RSN IE present

enum RTL8723BEMethodIndex {
    kMethodScan           = 0,
    kMethodGetScanResults = 1,
    kMethodConnect        = 2,
    kMethodDisconnect     = 3,
    kMethodGetStatus      = 4,
    kMethodSetAntenna     = 5,
    // Diagnostics (appended; indices above are ABI-stable for the GUI).
    kMethodReadReg        = 6,  // in: addr, width(1/2/4)   out: value
    kMethodWriteReg       = 7,  // in: addr, width, value   (administrator only)
    kMethodReadRF         = 8,  // in: rf offset            out: 20-bit value
    kMethodWriteRF        = 9,  // in: rf offset, value     (administrator only)
    kMethodGetDiag        = 10, // out: RTL8723BEDiag
    kMethodIQCalibrate    = 11, // out: bit0 path A (S1), bit1 path B (S0) calibrated (administrator only)
    kNumberOfMethods      = 12
};

struct RTL8723BEDiag {
    uint32_t version;          // RTL8723BE_DIAG_VERSION
    uint32_t init_stage;       // last completed hardware-init stage (see kext log)
    uint32_t fw_version;       // (version << 16) | subversion
    uint32_t mcufwdl;          // REG_MCUFWDL
    uint32_t cr;               // REG_CR
    uint32_t rcr;              // REG_RCR
    uint32_t himr, hisr;
    uint32_t rxdma_ctrl;       // REG_RXDMA_CONTROL (0x286) | RXPKT_NUM (0x287) << 8
    uint32_t rf_chnlbw;        // RF 0x18
    uint32_t rf_mode;          // RF 0x00
    uint32_t bb_ofdm_cca;      // OFDM CCA hits (0xDA0[15:0]) - BB detected OFDM preambles
    uint32_t bb_cck_cca;       // CCK CCA hits (0xA60) - BB detected CCK/DSSS preambles
    uint32_t reg_948, reg_92c, reg_4c, reg_765, reg_76e, reg_67;
    uint32_t interrupts;       // filter hits
    uint32_t rx_desc_done;     // descriptors returned by hardware
    uint32_t rx_mgmt, rx_beacons, rx_data, rx_ctrl, rx_crc_err, rx_dropped;
    uint32_t tx_submitted, tx_ring_full;
    uint16_t efuse_used;
    uint8_t  efuse_autoload_ok;
    uint8_t  package_type;
    uint8_t  ant_num;          // 1 or 2 (from eFuse 0xC3 / boot-arg)
    uint8_t  ant_path;         // 1 = main (S1), 2 = aux (S0)
    uint8_t  channel;
    uint8_t  reserved;
    uint16_t svid, smid;
    // v2: per-rate RX quality and unicast data path accounting
    uint32_t rx_ok_cck, rx_ok_ofdm, rx_ok_ht;      // good frames by modulation
    uint32_t rx_crc_cck, rx_crc_ofdm, rx_crc_ht;   // CRC failures by modulation (needs RCR ACRC32)
    uint32_t uc_data_rx;       // protected data frames from our BSSID to our MAC
    uint32_t uc_delivered;     // ...decrypted and handed to the stack
    uint32_t uc_replay, uc_mic_fail, bc_delivered, bc_mic_fail;
    uint32_t last_uc_fc_pn_lo; // FC(16) | PN[15:0] of the last unicast-to-us frame
    uint32_t last_uc_rate_len; // rxmcs(8) << 16 | len
    // v3: payload byte counters (Ethernet frames delivered to / accepted from the stack).
    // macOS 26 does not fold IONetworkInterface input stats into if_data, so apps use these.
    uint64_t rx_bytes;
    uint64_t tx_bytes;
};
#define RTL8723BE_DIAG_VERSION 3

enum RTL8723BEWifiState {
    kRTLStateDisconnected   = 0,
    kRTLStateScanning       = 1,
    kRTLStateAuthenticating = 2,
    kRTLStateAssociating    = 3,
    kRTLStateHandshake      = 4,
    kRTLStateConnected      = 5
};

struct RTL8723BEDiscoveredAP {
    uint8_t  bssid[6];
    char     ssid[RTL8723BE_MAX_SSID_LEN + 1];
    uint8_t  channel;
    int8_t   rssi;
    union {
        uint8_t is_wpa2;              // Legacy: non-zero if WPA/WPA2
        uint8_t security_type;        // New: SECURITY_TYPE_* enum value
    };
    uint16_t beacon_interval;
    uint16_t capabilities;
    // PHY mode: 0=unknown, 1=CCK (802.11b), 2=OFDM (802.11g), 3=HT (802.11n 20MHz)
    uint8_t  phy_mode;
    // For HT: MCS index (0-7), for CCK/OFDM: rate index
    uint8_t  mcs_or_rate;
    uint8_t  reserved[2]; // padding for alignment
};

struct RTL8723BEScanResults {
    uint32_t count;
    struct RTL8723BEDiscoveredAP aps[RTL8723BE_MAX_SCAN_APS];
};

struct RTL8723BEConnectParams {
    char     ssid[RTL8723BE_MAX_SSID_LEN + 1];
    char     passphrase[RTL8723BE_MAX_PASSPHRASE_LEN + 1];
    uint8_t  bssid[6];
    uint8_t  security_type;  // SECURITY_TYPE_* enum: open, wpa, etc.
};

struct RTL8723BEStatus {
    uint32_t state;
    uint8_t  mac[6];
    uint8_t  bssid[6];
    char     ssid[RTL8723BE_MAX_SSID_LEN + 1];
    uint8_t  channel;
    int8_t   rssi;
    uint8_t  antenna; // 1 = Main, 2 = Aux
    // Alignment padding before uint64_t fields (8-byte alignment required)
    // After antenna at offset 51, we need 4 bytes padding to reach offset 56 for tx_packets
    uint64_t tx_packets;
    uint64_t rx_packets;
    uint64_t tx_errors;
    uint64_t rx_errors;
};

// ============================================================================
// Compile-time layout verification (sizeof / offsetof)
// ============================================================================
// These values are computed based on natural C/C++ struct layout with standard
// alignment rules. On macOS/iOS kernel (KPI), structs use natural alignment
// without packed attributes for ABI compatibility with the C++ kext source.

// RTL8723BEDiscoveredAP: 50 bytes
// - bssid[6]: offset 0
// - ssid[33]: offset 6
// - channel: offset 39
// - rssi: offset 40
// - is_wpa2: offset 41
// - beacon_interval: offset 42 (aligned to 2)
// - capabilities: offset 44
// - phy_mode: offset 46
// - mcs_or_rate: offset 47
// - reserved[2]: offset 48
RTL8723BE_STATIC_ASSERT(sizeof(struct RTL8723BEDiscoveredAP) == 50,
    "RTL8723BEDiscoveredAP size must be 50 bytes");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiscoveredAP, bssid) == 0,
    "bssid offset must be 0");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiscoveredAP, ssid) == 6,
    "ssid offset must be 6");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiscoveredAP, channel) == 39,
    "channel offset must be 39");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiscoveredAP, rssi) == 40,
    "rssi offset must be 40");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiscoveredAP, is_wpa2) == 41,
    "is_wpa2 offset must be 41");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiscoveredAP, beacon_interval) == 42,
    "beacon_interval offset must be 42");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiscoveredAP, capabilities) == 44,
    "capabilities offset must be 44");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiscoveredAP, phy_mode) == 46,
    "phy_mode offset must be 46");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiscoveredAP, mcs_or_rate) == 47,
    "mcs_or_rate offset must be 47");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiscoveredAP, reserved) == 48,
    "reserved offset must be 48");

// RTL8723BEScanResults: 1604 bytes (4 + 50*32)
RTL8723BE_STATIC_ASSERT(sizeof(struct RTL8723BEScanResults) == 4 + 50 * RTL8723BE_MAX_SCAN_APS,
    "RTL8723BEScanResults size must be 4 + 50 * MAX_SCAN_APS");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEScanResults, count) == 0,
    "count offset must be 0");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEScanResults, aps) == 4,
    "aps offset must be 4");

// RTL8723BEConnectParams: 105 bytes (33 + 65 + 6 + 1 = 105)
// - ssid[33]: offset 0
// - passphrase[65]: offset 33
// - bssid[6]: offset 98
// - security_type: offset 104
RTL8723BE_STATIC_ASSERT(sizeof(struct RTL8723BEConnectParams) == 105,
    "RTL8723BEConnectParams size must be 105 bytes");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEConnectParams, ssid) == 0,
    "ssid offset must be 0");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEConnectParams, passphrase) == 33,
    "passphrase offset must be 33");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEConnectParams, bssid) == 98,
    "bssid offset must be 98");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEConnectParams, security_type) == 104,
    "security_type offset must be 104");

// RTL8723BEStatus: 88 bytes with natural alignment
// - state (4) at 0
// - mac (6) at 4
// - bssid (6) at 10
// - ssid (33) at 16
// - channel (1) at 49
// - rssi (1) at 50
// - antenna (1) at 51
// - padding (4) at 52 for uint64_t alignment
// - tx_packets (8) at 56
// - rx_packets (8) at 64
// - tx_errors (8) at 72
// - rx_errors (8) at 80
// Total: 88 bytes
RTL8723BE_STATIC_ASSERT(sizeof(struct RTL8723BEStatus) == 88,
    "RTL8723BEStatus size must be 88 bytes");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEStatus, state) == 0,
    "state offset must be 0");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEStatus, mac) == 4,
    "mac offset must be 4");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEStatus, bssid) == 10,
    "bssid offset must be 10");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEStatus, ssid) == 16,
    "ssid offset must be 16");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEStatus, channel) == 49,
    "channel offset must be 49");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEStatus, rssi) == 50,
    "rssi offset must be 50");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEStatus, antenna) == 51,
    "antenna offset must be 51");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEStatus, tx_packets) == 56,
    "tx_packets offset must be 56");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEStatus, rx_packets) == 64,
    "rx_packets offset must be 64");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEStatus, tx_errors) == 72,
    "tx_errors offset must be 72");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEStatus, rx_errors) == 80,
    "rx_errors offset must be 80");

// RTL8723BEDiag: 200 bytes with natural alignment
RTL8723BE_STATIC_ASSERT(sizeof(struct RTL8723BEDiag) == 200,
    "RTL8723BEDiag size must be 200 bytes");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiag, version) == 0,
    "version offset must be 0");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiag, init_stage) == 4,
    "init_stage offset must be 4");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiag, fw_version) == 8,
    "fw_version offset must be 8");
RTL8723BE_STATIC_ASSERT(offsetof(struct RTL8723BEDiag, mcufwdl) == 12,
    "mcufwdl offset must be 12");

#endif // _RTL8723BE_IPC_H_