#!/usr/bin/env bash
set -euo pipefail
umask 077

cd "$(dirname "$0")/../.."
out="$PWD/build/artifacts"
mkdir -p "$out"
scratch="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/guitartuner.XXXXXX")"
keychain=
profile_path=

cleanup() {
    if [[ -n "$keychain" ]]; then security delete-keychain "$keychain" >/dev/null 2>&1 || true; fi
    if [[ -n "$profile_path" ]]; then rm -f "$profile_path"; fi
    rm -rf "$scratch"
}
trap cleanup EXIT

xcode=(xcodebuild -project GuitarTuner.xcodeproj -scheme GuitarTuner
       -configuration Release -destination 'generic/platform=iOS'
       -derivedDataPath "$scratch/DerivedData"
       CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}")

case "${1:-}" in
    unsigned)
        "${xcode[@]}" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
        app="$scratch/DerivedData/Build/Products/Release-iphoneos/GuitarTuner.app"
        test -x "$app/GuitarTuner"
        mkdir "$scratch/Payload"
        ditto "$app" "$scratch/Payload/GuitarTuner.app"
        ditto -c -k --keepParent "$scratch/Payload" "$scratch/GuitarTuner-unsigned.ipa"
        unzip -tq "$scratch/GuitarTuner-unsigned.ipa"
        mv -f "$scratch/GuitarTuner-unsigned.ipa" "$out/"
        exit 0
        ;;
    signed) ;;
    *)
        echo 'Usage: build-ipa.sh {unsigned|signed}' >&2
        exit 2
        ;;
esac

missing=''
for var in IOS_CERTIFICATE_BASE64 IOS_CERTIFICATE_PASSWORD IOS_PROVISIONING_PROFILE_BASE64 IOS_ARTIFACT_PASSPHRASE; do
    if [[ -z "${!var:-}" ]]; then missing="$missing $var"; fi
done
if [[ -n "$missing" ]]; then
    printf 'Missing signing secrets:%s\n' "$missing" >&2
    exit 2
fi

artifact_passphrase="$IOS_ARTIFACT_PASSPHRASE"
unset IOS_ARTIFACT_PASSPHRASE
printf '%s' "$IOS_CERTIFICATE_BASE64" | /usr/bin/base64 -D > "$scratch/certificate.p12"
printf '%s' "$IOS_PROVISIONING_PROFILE_BASE64" | /usr/bin/base64 -D > "$scratch/profile.mobileprovision"
unset IOS_CERTIFICATE_BASE64 IOS_PROVISIONING_PROFILE_BASE64
security cms -D -i "$scratch/profile.mobileprovision" -o "$scratch/profile.plist"

python3 - "$scratch/profile.plist" "$scratch/export.plist" > "$scratch/profile-settings" <<'PY'
from datetime import datetime
from pathlib import Path
import plistlib
import re
import sys

def require(condition, message):
    if not condition:
        raise SystemExit(message)

profile = plistlib.loads(Path(sys.argv[1]).read_bytes())
team = profile["TeamIdentifier"][0]
prefix, _, bundle = profile["Entitlements"]["application-identifier"].partition(".")
uuid = profile["UUID"]
require(bool(re.fullmatch(r"[A-Z0-9]{10}", team)), "Invalid Apple team ID.")
require(bool(prefix) and bool(re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", bundle)),
        "Use an explicit App ID for GuitarTuner.")
require(bool(re.fullmatch(r"[A-Fa-f0-9-]{36}", uuid)), "Invalid provisioning profile UUID.")
require(bool(profile.get("ProvisionedDevices")) and not profile.get("ProvisionsAllDevices")
        and profile["Entitlements"].get("get-task-allow") is False,
        "Use an Ad Hoc profile that includes the target iPhone.")
expires = profile["ExpirationDate"]
require(expires > datetime.now(expires.tzinfo), "The Ad Hoc provisioning profile has expired.")
options = {
    "method": "release-testing",
    "signingStyle": "manual",
    "signingCertificate": "Apple Distribution",
    "teamID": team,
    "provisioningProfiles": {bundle: uuid},
}
Path(sys.argv[2]).write_bytes(plistlib.dumps(options))
print(team, bundle, uuid)
PY
read -r team bundle profile_id < "$scratch/profile-settings"

keychain="$scratch/guitartuner.keychain-db"
keychain_password="$(openssl rand -hex 32)"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$scratch/certificate.p12" -P "$IOS_CERTIFICATE_PASSWORD" -f pkcs12 -k "$keychain" -T /usr/bin/codesign
unset IOS_CERTIFICATE_PASSWORD
security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain"
if ! security find-identity -v -p codesigning "$keychain" | grep -q 'Apple Distribution:'; then
    echo 'No valid Apple Distribution signing identity. Export the certificate with its private key.' >&2
    exit 2
fi

# Xcode 16+ uses the UserData location.
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$profiles"
profile_path="$profiles/$profile_id.mobileprovision"
install -m 600 "$scratch/profile.mobileprovision" "$profile_path"

"${xcode[@]}" -archivePath "$scratch/GuitarTuner.xcarchive" \
    CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="$team" CODE_SIGN_IDENTITY="Apple Distribution" \
    PRODUCT_BUNDLE_IDENTIFIER="$bundle" PROVISIONING_PROFILE_SPECIFIER="$profile_id" archive
xcodebuild -exportArchive -archivePath "$scratch/GuitarTuner.xcarchive" \
    -exportPath "$scratch/export" -exportOptionsPlist "$scratch/export.plist"

ipa="$scratch/export/GuitarTuner.ipa"
unzip -tq "$ipa"
unzip -q "$ipa" -d "$scratch/verify"
app="$scratch/verify/Payload/GuitarTuner.app"
/usr/bin/codesign --verify --strict --deep "$app"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")" = "$bundle"
security cms -D -i "$app/embedded.mobileprovision" -o "$scratch/embedded.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :UUID' "$scratch/embedded.plist")" = "$profile_id"

# A public Actions artifact must not expose the device identifiers in the embedded profile.
printf '%s\n' "$artifact_passphrase" | gpg --batch --yes --no-symkey-cache --pinentry-mode loopback \
    --passphrase-fd 0 --symmetric --cipher-algo AES256 --compress-algo none \
    --output "$scratch/GuitarTuner.ipa.gpg" "$ipa"
mv -f "$scratch/GuitarTuner.ipa.gpg" "$out/"
