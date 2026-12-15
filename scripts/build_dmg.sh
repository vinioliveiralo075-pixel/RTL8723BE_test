#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Issen Software Group
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="RTL8723BE Wireless Utility.app"
APP_BUNDLE="${PROJECT_DIR}/build/${APP_NAME}"
DMG_ROOT="${PROJECT_DIR}/build/dmg_staging"
DMG_OUT="${PROJECT_DIR}/dist/RTL8723BE_WiFi_Installer.dmg"

echo "=== Building Native macOS GUI Application & DMG Installer ==="

# 1. Ensure build directory exists before any compilation
mkdir -p "${PROJECT_DIR}/build"

# 2. Ensure kext and CLI are built (using Makefile with macOS 13.7 deployment target)
echo "[*] Building kext and CLI via Makefile..."
make -C "${PROJECT_DIR}" all || { echo "ERROR: Make build failed"; exit 1; }

# 3. Verify kext binary exists
if [[ ! -f "${PROJECT_DIR}/build/RTL8723BEWiFi.kext/Contents/MacOS/RTL8723BEWiFi" ]]; then
    echo "ERROR: Kext binary not found after build"
    exit 1
fi

# 4. Verify CLI binary exists
if [[ ! -f "${PROJECT_DIR}/tools/rtl8723be_cli" ]]; then
    echo "ERROR: CLI binary not found after build"
    exit 1
fi

# 5. Prepare .app bundle layout
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"

# 6. Reuse the checked-in icon; packaging must not depend on a live graphics session.
cp "${PROJECT_DIR}/gui/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"

# 7. Compile Swift GUI binary (macOS 13.7 deployment target matching kext)
echo "[*] Compiling Swift/AppKit GUI binary..."
swiftc -O -parse-as-library -swift-version 5 -target x86_64-apple-macosx13.7 \
    -import-objc-header "${PROJECT_DIR}/gui/RTL8723BEBridge.h" \
    -framework AppKit -framework SwiftUI -framework IOKit -framework ServiceManagement \
    "${PROJECT_DIR}"/gui/Sources/*.swift "${PROJECT_DIR}"/gui/Sources/Views/*.swift \
    -o "${APP_BUNDLE}/Contents/MacOS/RTL8723BEWirelessUtility"

# 8. Populate Bundle Resources (Info.plist, RTL8723BEWiFi.kext, rtl8723be_cli, stage_opencore.sh)
cp "${PROJECT_DIR}/gui/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
cp -R "${PROJECT_DIR}/build/RTL8723BEWiFi.kext" "${APP_BUNDLE}/Contents/Resources/RTL8723BEWiFi.kext"
cp "${PROJECT_DIR}/tools/rtl8723be_cli" "${APP_BUNDLE}/Contents/Resources/rtl8723be_cli"
cp "${PROJECT_DIR}/scripts/load_test_kext.sh" "${APP_BUNDLE}/Contents/Resources/load_test_kext.sh"
cp "${PROJECT_DIR}/docs/TESTING.md" "${APP_BUNDLE}/Contents/Resources/Testing Guide.txt"
mkdir -p "${APP_BUNDLE}/Contents/Resources/Licenses"
cp "${PROJECT_DIR}/LICENSE" "${PROJECT_DIR}/NOTICE.md" "${PROJECT_DIR}/LICENSES/"*.txt "${APP_BUNDLE}/Contents/Resources/Licenses/"

# 8b. Fix permissions on kext bundle and resources
find "${APP_BUNDLE}/Contents/Resources/RTL8723BEWiFi.kext" -type f -name "*.so" -exec chmod 755 {} \; 2>/dev/null || true
find "${APP_BUNDLE}/Contents/Resources/RTL8723BEWiFi.kext" -type f -name "RTL8723BEWiFi" -exec chmod 755 {} \; 2>/dev/null || true
chmod +x "${APP_BUNDLE}/Contents/Resources/rtl8723be_cli" 2>/dev/null || true
chmod +x "${APP_BUNDLE}/Contents/Resources/load_test_kext.sh" 2>/dev/null || true

# 9. Sign the .app bundle (optional via SIGN_APP_IDENTITY)
if [[ -n "${SIGN_APP_IDENTITY:-}" ]]; then
    echo "[*] Signing app bundle with identity: ${SIGN_APP_IDENTITY}"
    codesign --force --deep --sign "${SIGN_APP_IDENTITY}" "${APP_BUNDLE}" || { echo "ERROR: codesign failed"; exit 1; }
    codesign --verify --deep --strict "${APP_BUNDLE}" || { echo "ERROR: codesign verify failed"; exit 1; }
    echo "[+] Signed and verified ${APP_BUNDLE}"
else
    # Fall back to ad-hoc signing if no identity provided
    echo "[*] Using ad-hoc signing (no SIGN_APP_IDENTITY provided)"
    codesign --force --deep --sign - "${APP_BUNDLE}" || { echo "ERROR: codesign failed"; exit 1; }
    codesign --verify --deep --strict "${APP_BUNDLE}" || { echo "ERROR: codesign verify failed"; exit 1; }
    echo "[+] Signed and verified ${APP_BUNDLE} (ad-hoc)"
fi

# 10. Build the installer package (app -> /Applications, CLI -> /usr/local/bin).
#    The kext stays inside the app and is loaded after login only; it is never installed
#    where macOS would start it at boot. Nothing touches NVRAM or the EFI partition.
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${PROJECT_DIR}/src/Info.plist")"
PKG_WORK="${PROJECT_DIR}/build/pkg"
PKG_ROOT="${PKG_WORK}/root"
rm -rf "${PKG_WORK}"
mkdir -p "${PKG_ROOT}/Applications" "${PKG_ROOT}/usr/local/bin" "${PKG_WORK}/resources"
ditto "${APP_BUNDLE}" "${PKG_ROOT}/Applications/${APP_NAME}"
cp "${PROJECT_DIR}/tools/rtl8723be_cli" "${PKG_ROOT}/usr/local/bin/rtl8723be_cli"
pkgbuild --analyze --root "${PKG_ROOT}" "${PKG_WORK}/component.plist"
# Never let Installer "relocate" the app onto some other copy with the same bundle ID.
i=0
while /usr/libexec/PlistBuddy -c "Print :${i}" "${PKG_WORK}/component.plist" >/dev/null 2>&1; do
    /usr/libexec/PlistBuddy -c "Delete :${i}:BundleIsRelocatable" "${PKG_WORK}/component.plist" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :${i}:BundleIsRelocatable bool false" "${PKG_WORK}/component.plist"
    i=$((i + 1))
done
# 10b. Ensure installer scripts are executable
chmod +x "${PROJECT_DIR}/installer/scripts/preinstall" "${PROJECT_DIR}/installer/scripts/postinstall" 2>/dev/null || true

# 10c. Sign the component package if SIGN_PKG_IDENTITY is set
SIGN_FLAG=""
if [[ -n "${SIGN_PKG_IDENTITY:-}" ]]; then
    echo "[*] Signing component package with identity: ${SIGN_PKG_IDENTITY}"
    SIGN_FLAG="--sign ${SIGN_PKG_IDENTITY}"
fi
pkgbuild --root "${PKG_ROOT}" --component-plist "${PKG_WORK}/component.plist" \
    --scripts "${PROJECT_DIR}/installer/scripts" \
    --identifier com.rtl8723be.macos.wifi.pkg --version "${VERSION}" --install-location / \
    ${SIGN_FLAG} "${PKG_WORK}/RTL8723BE-component.pkg" || { echo "ERROR: pkgbuild failed"; exit 1; }
cp "${PROJECT_DIR}/installer/resources/"*.txt "${PKG_WORK}/resources/"
{ cat "${PROJECT_DIR}/LICENSE"; printf '\n\n'; cat "${PROJECT_DIR}/NOTICE.md"; printf '\n\n'; \
  cat "${PROJECT_DIR}/LICENSES/LicenseRef-rtlwifi-firmware.txt"; } > "${PKG_WORK}/resources/License.txt"
sed "s/__VERSION__/${VERSION}/" "${PROJECT_DIR}/installer/Distribution.xml" > "${PKG_WORK}/Distribution.xml"
PKG_OUT="${PKG_WORK}/RTL8723BE WiFi ${VERSION}.pkg"
# 10d. Sign the installer package if SIGN_PKG_IDENTITY is set
if [[ -n "${SIGN_PKG_IDENTITY:-}" ]]; then
    productbuild --distribution "${PKG_WORK}/Distribution.xml" --resources "${PKG_WORK}/resources" \
        --package-path "${PKG_WORK}" --sign "${SIGN_PKG_IDENTITY}" "${PKG_OUT}" || { echo "ERROR: productbuild failed"; exit 1; }
else
    productbuild --distribution "${PKG_WORK}/Distribution.xml" --resources "${PKG_WORK}/resources" \
        --package-path "${PKG_WORK}" "${PKG_OUT}" || { echo "ERROR: productbuild failed"; exit 1; }
fi
pkgutil --check-signature "${PKG_OUT}" >/dev/null 2>&1 || true
echo "[+] Installer package: ${PKG_OUT}"

# 11. Assemble DMG: installer, uninstaller, docs and licence.
rm -rf "${DMG_ROOT}"
mkdir -p "${DMG_ROOT}"
cp "${PKG_OUT}" "${DMG_ROOT}/Install RTL8723BE WiFi.pkg"
cp "${PROJECT_DIR}/scripts/uninstall.sh" "${DMG_ROOT}/uninstall.sh"
cp "${PROJECT_DIR}/installer/resources/welcome.txt" "${DMG_ROOT}/Read Me.txt"
mkdir -p "${DMG_ROOT}/Licenses"
cp "${PROJECT_DIR}/LICENSE" "${PROJECT_DIR}/NOTICE.md" "${PROJECT_DIR}/LICENSES/"*.txt "${DMG_ROOT}/Licenses/"

mkdir -p "${PROJECT_DIR}/dist"
rm -f "${DMG_OUT}"
hdiutil create -volname "RTL8723BE WiFi ${VERSION}" \
    -srcfolder "${DMG_ROOT}" \
    -ov -format UDZO \
    "${DMG_OUT}"

hdiutil verify "${DMG_OUT}"
echo "[+] DMG Installer successfully built and verified at: ${DMG_OUT}"
