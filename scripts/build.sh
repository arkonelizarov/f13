#!/bin/bash
# Builds F13 with Xcode. Needs XcodeGen.
# Usage: build.sh [--install] | build.sh --test | build.sh --screenshot | build.sh --release [BUILD_SETTING=VALUE ...]
# --release needs your developer team in Config/Local.xcconfig: it signs with Developer ID, has Apple notarize the
# app and writes build/F13.dmg, which people download, and build/F13.zip, which updates use. The other builds are
# signed for this Mac only.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
if [[ ${1:-} == --release && -n $(git status --porcelain) ]]; then
	echo "Commit your changes first: a release is built from a commit." >&2
	exit 1
fi
# macOS may know only the F13 in Applications. At login it could otherwise open one of these copies instead.
forget_copies() {
	local lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
	find "$root/build" -name F13.app -prune -exec "$lsregister" -u {} \; >/dev/null 2>&1 || true
}
trap forget_copies EXIT
mkdir -p build/F13.iconset build/tools

swiftc -swift-version 6 -parse-as-library -o build/tools/icon Sources/F13/Logo.swift scripts/icon.swift
build/tools/icon build/F13.iconset
iconutil -c icns build/F13.iconset -o build/F13.icns
xcodegen generate --quiet

case ${1:-} in
--test)
	xcodebuild test -quiet -project F13.xcodeproj -scheme Tests -destination "platform=macOS,arch=arm64" -derivedDataPath build/xcode.noindex
	# The processes that Claude starts, for real but outside the app.
	exec scripts/test-mcp-process.sh
	;;
--screenshot)
	# Draws the real window with made-up keyboards. Opens nothing and changes no keys.
	swiftc -swift-version 6 -parse-as-library -emit-library -static -emit-module -module-name F13Core \
		-emit-module-path build/tools/F13Core.swiftmodule -o build/tools/libF13Core.a Sources/F13Core/*.swift
	swiftc -swift-version 6 -I build/tools -L build/tools -lF13Core -o build/tools/screenshot \
		scripts/screenshot/main.swift $(ls Sources/F13/*.swift | grep -v F13App.swift)
	mkdir -p build/pictures
	build/tools/screenshot build/pictures
	cp build/pictures/screenshot.png docs/screenshot.png
	cp build/F13.iconset/icon_256x256.png docs/icon.png
	exit
	;;
--release)
	# A public build without these could never update itself.
	settings=$(xcodebuild -showBuildSettings -project F13.xcodeproj -scheme F13 -configuration Release "${@:2}" 2>/dev/null)
	for name in DEVELOPMENT_TEAM F13_UPDATE_REPOSITORY; do
		value=$(sed -n "s/^ *$name = //p" <<<"$settings" | head -1)
		if [[ -z $value ]]; then
			echo "Set $name in Config/Local.xcconfig first." >&2
			exit 1
		fi
	done
	archive=build/release.noindex/F13.xcarchive
	info=build/release.noindex/app/F13.app/Contents/Info.plist
	uuid() { xcrun dwarfdump --uuid "$1" | awk '{ print $2 }'; }
	rm -rf build/release.noindex build/F13.zip build/F13.dmg
	mkdir -p build/release.noindex
	xcodebuild archive -quiet -project F13.xcodeproj -scheme F13 -configuration Release \
		-destination "generic/platform=macOS" -derivedDataPath build/xcode.noindex -archivePath "$archive" \
		-allowProvisioningUpdates "${@:2}"
	xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist Config/Export/ExportOptions.plist \
		-exportPath build/release.noindex/upload -allowProvisioningUpdates
	echo "Uploaded. Waiting for Apple's check…"
	for _ in $(seq 1 60); do
		if xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath build/release.noindex/app >/dev/null 2>&1; then
			# Without --norsrc the archive holds ._ files, and the signature breaks for people who use plain unzip.
			ditto -c -k --norsrc --keepParent build/release.noindex/app/F13.app build/F13.zip
			unzip -q build/F13.zip -d build/release.noindex/unzipped
			if ! codesign --verify --deep --strict build/release.noindex/unzipped/F13.app; then
				rm build/F13.zip
				echo "The signature does not survive unzip." >&2
				exit 1
			fi
			echo "Ready: build/F13.zip"
			# Without these, a crash report of this release cannot be read. No later build removes them.
			symbols="symbols/$(plutil -extract CFBundleShortVersionString raw "$info")-$(plutil -extract CFBundleVersion raw "$info")"
			mkdir -p "$symbols"
			ditto "$archive/dSYMs/F13.app.dSYM" "$symbols/F13.app.dSYM"
			[[ $(uuid "$symbols/F13.app.dSYM") == "$(uuid build/release.noindex/app/F13.app/Contents/MacOS/F13)" ]] ||
				{ echo "The debug symbols belong to another build." >&2; exit 1; }
			# Holds the same app. The image itself is not signed: Xcode signs only apps with a certificate that Apple keeps.
			scripts/dmg/dmg.sh build/release.noindex/app/F13.app build/F13.dmg
			exit 0
		fi
		sleep 20
	done
	echo "Apple has not approved the app yet. See Xcode → Window → Organizer." >&2
	exit 1
	;;
esac

xcodebuild build -quiet -project F13.xcodeproj -scheme F13 -configuration Release \
	-destination "platform=macOS,arch=arm64" -derivedDataPath build/xcode.noindex CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
app=build/xcode.noindex/Build/Products/Release/F13.app
echo "Built: $app"

if [[ " $* " == *" --install "* ]]; then
	ditto "$app" /Applications/F13.app
	echo "Installed: /Applications/F13.app"
fi
