#!/usr/bin/env bash
# Builds target/ios/Horizon.ipa (arm64, Metal). Signed ad hoc (`codesign -s -`) so it installs
# on a jailbroken device or in a simulator-style sideload; a real device wants your own signing
# identity. See IOS.md.
set -euo pipefail
cd "$(dirname "$0")/../.."

TARGET="${HORIZON_IOS_TARGET:-aarch64-apple-ios}"
PROFILE="${PROFILE:-release}"
# Controllers (gilrs) are the desktop's: the phones use Horizon's own touch controls.
# Sound is off unless asked for (`FEATURES=audio`): cpal's iOS backend is the first thing the
# title screen opens, and an audio stream that fails there takes the whole app with it.
FEATURES="${FEATURES-}"
# The release this IPA is, as the APK build reads the manifest: the game names it in its log
# and reports (horizon-core release.rs) instead of the crate's version.
export HORIZON_VERSION="${HORIZON_VERSION:-$(sed -n 's/.*android:versionName="\([^"]*\)".*/\1/p' packaging/android/AndroidManifest.xml)}"
# The iOS the app is for (`packaging/ios/Info.plist`): the dependencies' C code (ring's assembly)
# is built for the version the binary is linked against instead of the SDK's newest, which the
# linker warned about as "built for newer 'iOS' version".
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-15.0}"
OUT=target/ios
APP="$OUT/Payload/Horizon.app"

echo "[+] Building horizon-client for $TARGET ($PROFILE, features: $FEATURES)"
cargo build --profile "$PROFILE" --target "$TARGET" -p horizon-client --bin horizon-client \
  --no-default-features ${FEATURES:+--features "$FEATURES"}

rm -rf "$OUT/Payload"
mkdir -p "$APP"
cp "target/$TARGET/$PROFILE/horizon-client" "$APP/Horizon"
chmod +x "$APP/Horizon"
# Which build this is, beside the executable: the log names it at startup ("Horizon build ..."),
# so a report from a device says whether it is the build that was just made.
printf '%s %s\n' "$(git rev-parse --short HEAD 2>/dev/null || echo no-git)" \
  "$(date -u +%Y-%m-%dT%H:%MZ)" > "$APP/build-stamp.txt"
# The game looks for `resources` beside its executable (game/options.rs), which is the bundle.
if [ -d ".local/horizon-client/26.3" ]; then
  # CI moves it: the runner's disk is 14 GB and the prepared folder is a gigabyte more. On a
  # developer's machine the copy stays, so `horizon-prepare`'s output can be reused.
  if [ "${HORIZON_IOS_MOVE_RESOURCES:-0}" = "1" ]; then
    mv .local/horizon-client/26.3 "$APP/resources"
  else
    cp -R .local/horizon-client/26.3 "$APP/resources"
  fi
else
  echo "warning: .local/horizon-client/26.3 is missing: run packaging/ios/fetch_assets.py first," \
       "or the app starts without Minecraft's files" >&2
fi
sed "s/__VERSION__/$HORIZON_VERSION/g" packaging/ios/Info.plist > "$APP/Info.plist"
printf 'APPL????' > "$APP/PkgInfo"

# An ad hoc signature: no team, no profile. Enough for a jailbroken device and for `simctl`
# style sideloads; Xcode's own signing replaces it for a normal developer account.
# A restricted entitlement (more memory than the system's default ceiling) only when the signing
# profile carries it - see Horizon.entitlements; a free Apple ID cannot, and naming it there makes
# the install fail instead of the app.
SIGN_ENTITLEMENTS=""
if [ "${HORIZON_IOS_MEMORY_LIMIT:-0}" = "1" ]; then
  SIGN_ENTITLEMENTS="--entitlements packaging/ios/Horizon.entitlements"
  echo "[+] signing with the increased memory limit (Horizon.entitlements)"
fi
# Unquoted on purpose: empty means no words at all (macOS's bash is 3.2, where an empty array
# under `set -u` is an error).
# shellcheck disable=SC2086
codesign --force --sign - --timestamp=none $SIGN_ENTITLEMENTS "$APP" 2>/dev/null ||
  echo "warning: codesign failed (no signing identity on this host); the IPA is unsigned" >&2

(cd "$OUT" && rm -f Horizon.ipa && zip -qry Horizon.ipa Payload)
echo "[+] $OUT/Horizon.ipa ($(du -h "$OUT/Horizon.ipa" | cut -f1))"
