#!/bin/bash
set -euo pipefail

# ─────────────────────────────────────────────────
# publish_testflight.sh — Headless Archive, Validate & Upload to App Store Connect (TestFlight)
# Usage:
#   ./scripts/publish_testflight.sh [--bump] [--archive-only] [--validate-only] [--no-status]
# ─────────────────────────────────────────────────

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_FILE="${PROJECT_DIR}/PanSergiuszStickers.xcodeproj"
PBXPROJ="${PROJECT_FILE}/project.pbxproj"
SCHEME="PanSergiuszStickers"
BUNDLE_ID="pl.sergiuszmalcew.pansergiusz"
TEAM_ID="${APPLE_TEAM_ID:-YX94DR995G}"
KEY_ID="${APPLE_KEY_ID:-XFFL8G5R5T}"
ISSUER_ID="${APPLE_ISSUER_ID:-da827854-990e-48b1-b23c-e0afb4693929}"

ARCHIVE_PATH="${PROJECT_DIR}/build/PanSergiuszStickers.xcarchive"
EXPORT_PATH="${PROJECT_DIR}/build/TestFlightExport"
EXPORT_OPTIONS_PLIST="${PROJECT_DIR}/build/ExportOptions.plist"
DERIVED_DATA="${PROJECT_DIR}/build/DerivedData"

ARCHIVE_ONLY=false
VALIDATE_ONLY=false
AUTO_BUMP=false
SKIP_STATUS=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --archive-only) ARCHIVE_ONLY=true; shift ;;
        --validate-only) VALIDATE_ONLY=true; shift ;;
        --bump) AUTO_BUMP=true; shift ;;
        --no-status) SKIP_STATUS=true; shift ;;
        *) shift ;;
    esac
done

GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[0;33m'
RED='\033[0;31m'
NC='\033[0m'

echo -e "${CYAN}===================================================${NC}"
echo -e "${CYAN}pan Sergiusz — App Store Connect / TestFlight Publisher${NC}"
echo -e "${CYAN}===================================================${NC}"

# Locate App Store Connect API private key
KEY_PATH="${APPLE_PRIVATE_KEY_PATH:-}"
if [ -z "$KEY_PATH" ] || [ ! -f "$KEY_PATH" ]; then
    CANDIDATES=(
        "${PROJECT_DIR}/AuthKey_${KEY_ID}.p8"
        "${PROJECT_DIR}/scripts/AuthKey_${KEY_ID}.p8"
        "${HOME}/.appstoreconnect/private_keys/AuthKey_${KEY_ID}.p8"
    )
    for c in "${CANDIDATES[@]}"; do
        if [ -f "$c" ]; then
            KEY_PATH="$c"
            break
        fi
    done
fi

if [ -z "$KEY_PATH" ] || [ ! -f "$KEY_PATH" ]; then
    echo -e "${RED}✗ Error: AuthKey_${KEY_ID}.p8 not found.${NC}"
    echo -e "  Place it in ~/.appstoreconnect/private_keys/ or set APPLE_PRIVATE_KEY_PATH."
    exit 1
fi

export APPLE_KEY_ID="$KEY_ID"
export APPLE_ISSUER_ID="$ISSUER_ID"
export APPLE_PRIVATE_KEY_PATH="$KEY_PATH"

# Read current version & build from project.pbxproj
CURRENT_VERSION=$(grep -m1 "MARKETING_VERSION = " "$PBXPROJ" | sed -E 's/.*= ([^;]+);/\1/' | tr -d ' "')
CURRENT_BUILD=$(grep -m1 "CURRENT_PROJECT_VERSION = " "$PBXPROJ" | sed -E 's/.*= ([^;]+);/\1/' | tr -d ' "')

if [ "$AUTO_BUMP" = true ]; then
    NEW_BUILD=$((CURRENT_BUILD + 1))
    echo -e "${CYAN}▶ Auto-bumping build number: ${CURRENT_BUILD} -> ${NEW_BUILD}${NC}"
    sed -i '' -E "s/CURRENT_PROJECT_VERSION = [0-9]+;/CURRENT_PROJECT_VERSION = ${NEW_BUILD};/g" "$PBXPROJ"
    CURRENT_BUILD="$NEW_BUILD"
fi

echo -e "  ✓ App Name:         pan Sergiusz"
echo -e "  ✓ Bundle ID:        ${BUNDLE_ID}"
echo -e "  ✓ Developer Team:   ${TEAM_ID}"
echo -e "  ✓ API Key ID:       ${KEY_ID}"
echo -e "  ✓ Version:          ${CURRENT_VERSION} (Build ${CURRENT_BUILD})"
echo -e "  ✓ Key Path:         ${KEY_PATH}"

mkdir -p "${PROJECT_DIR}/build"
rm -rf "${ARCHIVE_PATH}" "${EXPORT_PATH}"

# 1. Build Release Archive
echo -e "\n${CYAN}▶ Step 1: Building Release Archive...${NC}"
xcodebuild archive \
    -project "${PROJECT_FILE}" \
    -scheme "${SCHEME}" \
    -destination "generic/platform=iOS" \
    -configuration Release \
    -archivePath "${ARCHIVE_PATH}" \
    -derivedDataPath "${DERIVED_DATA}" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "${KEY_PATH}" \
    -authenticationKeyID "${KEY_ID}" \
    -authenticationKeyIssuerID "${ISSUER_ID}" \
    DEVELOPMENT_TEAM="${TEAM_ID}" \
    CODE_SIGN_STYLE=Automatic

if [ ! -d "${ARCHIVE_PATH}" ]; then
    echo -e "${RED}✗ Archive failed: ${ARCHIVE_PATH} was not created.${NC}"
    exit 1
fi
echo -e "${GREEN}✓ Archive created:${NC} ${ARCHIVE_PATH}"

if [ "$ARCHIVE_ONLY" = true ]; then
    echo -e "${GREEN}✓ Archive-only mode complete.${NC}"
    open "${ARCHIVE_PATH}" || true
    exit 0
fi

# 2. Export Signed IPA
echo -e "\n${CYAN}▶ Step 2: Exporting signed IPA for App Store Connect...${NC}"
cat > "${EXPORT_OPTIONS_PLIST}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>export</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>${TEAM_ID}</string>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>uploadSymbols</key>
	<true/>
</dict>
</plist>
EOF

xcodebuild -exportArchive \
    -archivePath "${ARCHIVE_PATH}" \
    -exportOptionsPlist "${EXPORT_OPTIONS_PLIST}" \
    -exportPath "${EXPORT_PATH}" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "${KEY_PATH}" \
    -authenticationKeyID "${KEY_ID}" \
    -authenticationKeyIssuerID "${ISSUER_ID}"

IPA_FILE="$(find "${EXPORT_PATH}" -maxdepth 1 -name '*.ipa' | head -n 1)"
if [ -z "${IPA_FILE}" ] || [ ! -f "${IPA_FILE}" ]; then
    echo -e "${RED}✗ Export failed: no .ipa found in ${EXPORT_PATH}.${NC}"
    exit 1
fi
echo -e "${GREEN}✓ Exported signed IPA:${NC} ${IPA_FILE}"

# 3. Validate IPA with Apple
echo -e "\n${CYAN}▶ Step 3: Validating package with App Store Connect...${NC}"
xcrun altool --validate-app \
    -f "${IPA_FILE}" \
    -t ios \
    --api-key "${KEY_ID}" \
    --api-issuer "${ISSUER_ID}"

echo -e "${GREEN}✓ Package validated successfully by Apple!${NC}"

if [ "$VALIDATE_ONLY" = true ]; then
    echo -e "${GREEN}✓ Validate-only mode complete.${NC}"
    exit 0
fi

# 4. Upload IPA to App Store Connect / TestFlight
echo -e "\n${CYAN}▶ Step 4: Uploading to App Store Connect / TestFlight...${NC}"
xcrun altool --upload-app \
    -f "${IPA_FILE}" \
    -t ios \
    --api-key "${KEY_ID}" \
    --api-issuer "${ISSUER_ID}" \
    --show-progress

echo -e "\n${GREEN}===================================================${NC}"
echo -e "${GREEN}🎉 Uploaded pan Sergiusz ${CURRENT_VERSION} (Build ${CURRENT_BUILD}) to TestFlight!${NC}"
echo -e "${GREEN}===================================================${NC}"

if [ "$SKIP_STATUS" = false ] && [ -x "${PROJECT_DIR}/scripts/status.sh" ]; then
    echo -e "\n${CYAN}Checking App Store Connect status...${NC}"
    "${PROJECT_DIR}/scripts/status.sh" || true
fi
