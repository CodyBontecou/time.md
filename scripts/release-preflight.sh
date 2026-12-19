#!/usr/bin/env bash
# Release preflight checks for time.md (Sparkle / Developer ID distribution).
#
# Usage:
#   scripts/release-preflight.sh appcast [--require-current]
#       PUBLIC CI SAFE. No credentials, runs on Linux or macOS. Validates
#       appcast.xml (well-formed, required Sparkle fields, version/URL
#       consistency, unique/descending builds) and that site/appcast.xml is
#       identical. --require-current also requires the newest item to match
#       MARKETING_VERSION / CURRENT_PROJECT_VERSION in the Xcode project.
#   scripts/release-preflight.sh artifact [ZIP]
#       LOCAL / macOS ONLY. Validates the release ZIP produced by
#       `make release-mac`: code signature, Developer ID authority, hardened
#       runtime, stapled notarization ticket, Gatekeeper assessment, bundle
#       version vs project, and ZIP size vs appcast enclosure length.
#   scripts/release-preflight.sh notary
#       LOCAL ONLY. Verifies the notarytool keychain profile works
#       (NOTARY_PROFILE, default "notarytool-profile"). If APPLE_ID,
#       APPLE_TEAM_ID and APPLE_APP_SPECIFIC_PASSWORD are set (CI secrets)
#       they are used instead of a keychain profile.
#   scripts/release-preflight.sh all [ZIP]
#       appcast --require-current + notary + artifact.
set -uo pipefail
cd "$(dirname "$0")/.."

PBX=time.md.xcodeproj/project.pbxproj
VERSION=$(grep -m1 'MARKETING_VERSION' "$PBX" | sed 's/.*= //; s/[; ]//g')
BUILD=$(grep -m1 'CURRENT_PROJECT_VERSION' "$PBX" | sed 's/.*= //; s/[; ]//g')
fail=0
err() { echo "ERROR: $*" >&2; fail=1; }
die() { echo "ERROR: $*" >&2; exit 1; }
ok()  { echo "ok: $*"; }

check_appcast() {
  local require_current=0
  [ "${1:-}" = "--require-current" ] && require_current=1
  command -v python3 >/dev/null || die "python3 is required to validate appcast.xml"
  [ -f appcast.xml ] || die "appcast.xml not found at repo root"
  if [ -f site/appcast.xml ]; then
    if cmp -s appcast.xml site/appcast.xml; then ok "site/appcast.xml matches appcast.xml"
    else err "site/appcast.xml differs from appcast.xml. Fix: cp appcast.xml site/appcast.xml"; fi
  else
    err "site/appcast.xml missing. Fix: cp appcast.xml site/appcast.xml"
  fi
  python3 -I - appcast.xml "$VERSION" "$BUILD" "$require_current" <<'PY' || fail=1
import re, sys
import xml.etree.ElementTree as ET
path, version, build, require_current = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1"
S = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
problems = []
try:
    root = ET.parse(path).getroot()
except ET.ParseError as e:
    print(f"ERROR: {path} is not valid XML: {e}", file=sys.stderr); sys.exit(1)
items = root.findall("./channel/item")
if not items:
    print(f"ERROR: {path} has no <item> entries", file=sys.stderr); sys.exit(1)
seen_v, seen_b, last_b = set(), set(), None
for i, it in enumerate(items):
    title = (it.findtext("title") or f"item #{i+1}")
    def need(val, what):
        if not val or not val.strip(): problems.append(f"{title}: missing {what}")
        return (val or "").strip()
    sv = need(it.findtext(S + "shortVersionString"), "sparkle:shortVersionString")
    sb = need(it.findtext(S + "version"), "sparkle:version (build number)")
    need(it.findtext(S + "minimumSystemVersion"), "sparkle:minimumSystemVersion")
    need(it.findtext("pubDate"), "pubDate")
    enc = it.find("enclosure")
    if enc is None:
        problems.append(f"{title}: missing <enclosure>"); continue
    url = enc.get("url", "")
    expected = f"https://timemd.app/api/download-version?version={sv}"
    if url != expected: problems.append(f"{title}: enclosure url {url!r} != expected {expected!r}")
    if not re.fullmatch(r"[1-9][0-9]*", enc.get("length", "")): problems.append(f"{title}: enclosure length must be a positive integer byte count")
    sig = enc.get(S + "edSignature", "")
    if not re.fullmatch(r"[A-Za-z0-9+/]{86}==", sig): problems.append(f"{title}: sparkle:edSignature missing or not a valid base64 Ed25519 signature (run `make sign-update`)")
    if title != f"Version {sv}": problems.append(f"{title}: title does not match shortVersionString {sv}")
    if sv in seen_v: problems.append(f"{title}: duplicate version {sv}")
    if sb in seen_b: problems.append(f"{title}: duplicate build {sb}")
    seen_v.add(sv); seen_b.add(sb)
    if sb.isdigit():
        if last_b is not None and int(sb) >= last_b: problems.append(f"{title}: build {sb} not lower than previous item ({last_b}); keep newest first")
        last_b = int(sb)
    else: problems.append(f"{title}: build {sb!r} is not an integer")
top = items[0]
tv, tb = top.findtext(S + "shortVersionString"), top.findtext(S + "version")
if require_current and (tv != version or tb != build):
    problems.append(f"newest appcast item is {tv} (build {tb}) but project is {version} (build {build}); add an appcast entry (`make appcast-template`)")
elif not require_current and tb and tb.isdigit() and build.isdigit() and int(tb) > int(build):
    problems.append(f"newest appcast build {tb} is ahead of project build {build}")
if problems:
    for p in problems: print("ERROR:", p, file=sys.stderr)
    sys.exit(1)
print(f"ok: {path} valid, {len(items)} items, newest {tv} (build {tb})")
PY
}

notary_args() {
  if [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ] && [ -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]; then
    NOTARY_ARGS=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD")
  else
    NOTARY_ARGS=(--keychain-profile "${NOTARY_PROFILE:-notarytool-profile}")
  fi
}

check_notary() {
  [ "$(uname)" = Darwin ] || die "notary check needs macOS (xcrun notarytool)"
  notary_args
  if xcrun notarytool history "${NOTARY_ARGS[@]}" >/dev/null 2>&1; then ok "notarytool credentials work"
  else err "notarytool credentials not usable. Create the profile once with:
  xcrun notarytool store-credentials \"${NOTARY_PROFILE:-notarytool-profile}\" --apple-id <id> --team-id 67KC823C9A --password <app-specific-password>
  In CI set APPLE_ID, APPLE_TEAM_ID and APPLE_APP_SPECIFIC_PASSWORD secrets."; fi
}

check_artifact() {
  [ "$(uname)" = Darwin ] || die "artifact check needs macOS (codesign, stapler, spctl)"
  local zip="${1:-time.md-v$VERSION-macOS.zip}"
  [ -f "$zip" ] || die "$zip not found. Run 'make release-mac' first."
  local tmp; tmp=$(mktemp -d) || die "mktemp failed"
  trap 'rm -rf "$tmp"' RETURN
  ditto -x -k "$zip" "$tmp" || die "cannot unzip $zip"
  local app; app=$(find "$tmp" -maxdepth 2 -name '*.app' -print -quit)
  [ -n "$app" ] || die "no .app inside $zip"
  codesign --verify --deep --strict "$app" 2>/dev/null && ok "code signature valid" || err "codesign verification failed for $app"
  local info; info=$(codesign -dvv "$app" 2>&1)
  echo "$info" | grep -q 'Authority=Developer ID Application' && ok "signed with Developer ID" || err "not signed with a Developer ID Application certificate (got an Apple Development/distribution cert?)"
  echo "$info" | grep -q 'flags=.*runtime' && ok "hardened runtime enabled" || err "hardened runtime not enabled (required for notarization)"
  echo "$info" | grep -q 'TeamIdentifier=67KC823C9A' || err "unexpected TeamIdentifier"
  xcrun stapler validate "$app" >/dev/null 2>&1 && ok "notarization ticket stapled" || err "no valid stapled ticket. Run: xcrun stapler staple <app> (after notarytool reports Accepted), then re-zip"
  spctl --assess --type execute "$app" >/dev/null 2>&1 && ok "Gatekeeper accepts app" || err "Gatekeeper (spctl) rejects the app"
  local pv pb
  pv=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist" 2>/dev/null)
  pb=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist" 2>/dev/null)
  [ "$pv" = "$VERSION" ] && [ "$pb" = "$BUILD" ] && ok "bundle version $pv ($pb) matches project" || err "bundle is $pv ($pb) but project is $VERSION ($BUILD)"
  local size; size=$(stat -f%z "$zip")
  if python3 -I -c '
import sys, xml.etree.ElementTree as ET
S="{http://www.andymatuschak.org/xml-namespaces/sparkle}"
for it in ET.parse("appcast.xml").getroot().findall("./channel/item"):
    if it.findtext(S+"shortVersionString")==sys.argv[1]:
        sys.exit(0 if it.find("enclosure").get("length")==sys.argv[2] else 1)
sys.exit(2)' "$VERSION" "$size"; then ok "appcast length matches ZIP ($size bytes)"
  else err "appcast entry for $VERSION missing or its length != ZIP size $size. Update appcast.xml and site/appcast.xml"; fi
}

case "${1:-}" in
  appcast)  check_appcast "${2:-}" ;;
  artifact) check_artifact "${2:-}" ;;
  notary)   check_notary ;;
  all)      check_appcast --require-current; check_notary; check_artifact "${2:-}" ;;
  *) sed -n '2,24p' "$0"; exit 2 ;;
esac
if [ $fail -ne 0 ]; then echo "Release preflight FAILED" >&2; exit 1; fi
echo "Release preflight passed"
