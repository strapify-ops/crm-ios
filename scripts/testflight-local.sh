#!/usr/bin/env bash
# Build, sign and upload the CRM iPhone app to TestFlight from the MacBook (no CI).
#   scripts/testflight-local.sh [build-number]
# Same Mac setup as claudette-ios (MAC-SETUP.md there). Profiles "CRM App Store Comm" and
# "CRM StoreLogo App Store" installed. Settings from ~/.codebypass-signing.
set -euo pipefail
cd "$(dirname "$0")/.."
source "$HOME/.codebypass-signing"
: "${APPLE_TEAM_ID:?}" "${ASC_KEY_ID:?}" "${ASC_ISSUER_ID:?}"
KEY="$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"
[ -f "$KEY" ] || { echo "Missing $KEY"; exit 1; }

# GitHub builds were low numbers; Mac builds start at 100 and count up.
COUNTER="$HOME/.crm-build-number"
BUILD="${1:-$(( $(cat "$COUNTER" 2>/dev/null || echo 99) + 1 ))}"
OUT="$(mktemp -d)"

xcodegen generate
xcodebuild archive -project CRM.xcodeproj -scheme CRM -destination 'generic/platform=iOS' \
  -archivePath "$OUT/CRM.xcarchive" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Apple Distribution" \
  CR_PROFILE_APP="CRM App Store Comm" CR_PROFILE_NSE="CRM StoreLogo App Store" CURRENT_PROJECT_VERSION="$BUILD" \
  | tee "$OUT/archive.log" | grep -E "error:|ARCHIVE|\*\*" || true
grep -q "ARCHIVE SUCCEEDED" "$OUT/archive.log" || { echo "Archive failed: see $OUT/archive.log"; exit 1; }

sed "s/TEAM_ID_PLACEHOLDER/${APPLE_TEAM_ID}/" Config-ci/ExportOptions.plist > "$OUT/ExportOptions.plist"
xcodebuild -exportArchive -archivePath "$OUT/CRM.xcarchive" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" -authenticationKeyPath "$KEY" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
  | tee "$OUT/upload.log" | grep -E "error|Upload|EXPORT|\*\*" || true
grep -q "EXPORT SUCCEEDED" "$OUT/upload.log" || { echo "Upload failed: see $OUT/upload.log"; exit 1; }
echo "$BUILD" > "$COUNTER"
echo "Uploaded CRM build $BUILD. It shows in TestFlight after Apple finishes processing (5 to 15 minutes)."
