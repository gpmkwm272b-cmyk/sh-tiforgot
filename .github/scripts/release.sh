#!/usr/bin/env bash
# Builds, signs and uploads the app to TestFlight on any Mac with Xcode.
# Needs: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (the .p8 text), APPLE_TEAM_ID.
# Used by codemagic.yaml; mirrors .github/workflows/testflight.yml.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
APP_BASE_ID="${APP_BASE_ID:-com.gpmkwm272b.shtiforgot}"
export RUNNER_TEMP="${RUNNER_TEMP:-$(mktemp -d)}"
mkdir -p "$RUNNER_TEMP"

for name in ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8 APPLE_TEAM_ID; do
  [ -n "${!name:-}" ] || { echo "Eksik ortam değişkeni: $name"; exit 1; }
done

cleanup() {
  [ -f "${ASC_KEY_PATH:-}" ] && python3 .github/scripts/signing.py cleanup || true
  rm -rf ~/private_keys "$RUNNER_TEMP"/AuthKey_*.p8
}
trap cleanup EXIT

echo "== Xcode"
xcodebuild -version

echo "== API anahtarı"
body=$(printf '%s' "$ASC_KEY_P8" | tr -d '\r' | sed '/-----/d' | tr -d ' \n\t')
{ echo "-----BEGIN PRIVATE KEY-----"; printf '%s' "$body" | fold -w 64; echo; echo "-----END PRIVATE KEY-----"; } > "$RUNNER_TEMP/AuthKey_$ASC_KEY_ID.p8"
export ASC_KEY_PATH="$RUNNER_TEMP/AuthKey_$ASC_KEY_ID.p8"
python3 -m pip install --quiet pyjwt cryptography 2>/dev/null \
  || python3 -m pip install --quiet --break-system-packages pyjwt cryptography \
  || python3 -m pip install --quiet --user pyjwt cryptography

echo "== Planlama kontrolleri"
xcrun swiftc Shared/Planning.swift Shared/TurkeyCalendar.swift Checks/main.swift -o "$RUNNER_TEMP/planning-checks"
"$RUNNER_TEMP/planning-checks"

echo "== Sürüm numarası"
BUILD_NUMBER=$(python3 .github/scripts/signing.py next "$APP_BASE_ID")
export BUILD_NUMBER
sed -i '' "s/com.example.shtiforgot/$APP_BASE_ID/g" sh.tiforgot.xcodeproj/project.pbxproj
for plist in App/Info.plist Widgets/Info.plist Share/Info.plist; do
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$plist"
done
echo "Sürüm numarası: $BUILD_NUMBER"

echo "== Arşiv"
xcodebuild archive \
  -project sh.tiforgot.xcodeproj -scheme sh.tiforgot -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$RUNNER_TEMP/app.xcarchive" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- AD_HOC_CODE_SIGNING_ALLOWED=YES \
  PROVISIONING_PROFILE_SPECIFIER= > "$RUNNER_TEMP/archive.log" 2>&1 || { grep -E "error:" "$RUNNER_TEMP/archive.log" | head -40; exit 1; }
grep -q "ARCHIVE SUCCEEDED" "$RUNNER_TEMP/archive.log"

echo "== Geçici sertifika ve profiller"
( cd "$RUNNER_TEMP"
  openssl req -new -newkey rsa:2048 -nodes -keyout dist.key -out dist.csr -subj "/CN=sh.tiforgot CI" 2>/dev/null
  python3 "$ROOT/.github/scripts/signing.py" setup dist.csr "$APP_BASE_ID"
  openssl x509 -inform DER -in dist.cer -out dist.pem
  openssl pkcs12 -export -legacy -inkey dist.key -in dist.pem -out dist.p12 -passout pass:ci 2>/dev/null \
    || openssl pkcs12 -export -inkey dist.key -in dist.pem -out dist.p12 -passout pass:ci
  security create-keychain -p ci ci.keychain 2>/dev/null || true
  security set-keychain-settings ci.keychain
  security unlock-keychain -p ci ci.keychain
  security import dist.p12 -k ci.keychain -P ci -T /usr/bin/codesign -T /usr/bin/security
  security set-key-partition-list -S apple-tool:,apple: -s -k ci ci.keychain >/dev/null
  security list-keychains -d user -s ci.keychain $(security list-keychains -d user | tr -d '"')
  security find-identity -v -p codesigning ci.keychain )

echo "== İmzala"
p() { python3 -c "import json;print(json.load(open('$RUNNER_TEMP/profiles.json'))['$1'])"; }
cat > "$RUNNER_TEMP/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>provisioningProfiles</key><dict>
    <key>$APP_BASE_ID</key><string>$(p $APP_BASE_ID)</string>
    <key>$APP_BASE_ID.widgets</key><string>$(p $APP_BASE_ID.widgets)</string>
    <key>$APP_BASE_ID.share</key><string>$(p $APP_BASE_ID.share)</string>
  </dict>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
EOF
xcodebuild -exportArchive -archivePath "$RUNNER_TEMP/app.xcarchive" \
  -exportOptionsPlist "$RUNNER_TEMP/ExportOptions.plist" -exportPath "$RUNNER_TEMP/export" > "$RUNNER_TEMP/export.log" 2>&1 \
  || { grep -iE "error" "$RUNNER_TEMP/export.log" | head -20; exit 1; }

echo "== TestFlight'a yükle"
mkdir -p ~/private_keys && cp "$ASC_KEY_PATH" ~/private_keys/
xcrun altool --upload-app -t ios -f "$RUNNER_TEMP"/export/*.ipa --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" 2>&1 | tee "$RUNNER_TEMP/upload.log"
grep -qE "No errors uploading|UPLOAD SUCCEEDED" "$RUNNER_TEMP/upload.log"

echo "== Apple onayı"
python3 .github/scripts/signing.py wait "$APP_BASE_ID" "$BUILD_NUMBER"
