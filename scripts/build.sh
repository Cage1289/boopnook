#!/bin/zsh
# Builds Boopnook.app. The code keeps the name it started with, Rim.
#
#   scripts/build.sh [--release] [--toolchain swiftpm|swiftc] [--universal]
#                    [--sign IDENTITY] [--notarize PROFILE] [--out DIR]
#   scripts/build.sh --share      a zip for other people, in build/share
#
# --share builds a universal release and stops if your name, email or folders are
# anywhere in it. It is signed ad hoc, whatever .signing-identity says: a personal
# certificate puts your name and email in every copy. A Developer ID given with
# --sign is used, and shows your name by design.
#
# Signing: --sign, else RIM_SIGN_IDENTITY, else the identity named in the file
# .signing-identity (kept out of git), else ad hoc (--sign -). An ad hoc signature
# changes with every build, so macOS forgets Accessibility and other grants.
# Notarizing needs a "Developer ID Application" identity and a keychain profile
# made with `xcrun notarytool store-credentials` (or RIM_NOTARY_PROFILE).
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"

CONFIG=debug
TOOLCHAIN=swiftpm
UNIVERSAL=0
SHARE=0
IDENTITY="${RIM_SIGN_IDENTITY:-}"
[[ -z "$IDENTITY" && -s .signing-identity ]] && IDENTITY="$(<.signing-identity)"
IDENTITY="${IDENTITY:--}"
NOTARY="${RIM_NOTARY_PROFILE:-}"
OUT=""
while (( $# )); do
    case "$1" in
        --release) CONFIG=release ;;
        --toolchain) TOOLCHAIN="$2"; shift ;;
        --universal) UNIVERSAL=1 ;;
        --share) SHARE=1; CONFIG=release; TOOLCHAIN=swiftc; UNIVERSAL=1 ;;
        --sign) IDENTITY="$2"; shift ;;
        --notarize) NOTARY="$2"; shift ;;
        --out) OUT="$2"; shift ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done
if (( SHARE )); then
    [[ "$IDENTITY" == "Developer ID Application"* ]] || IDENTITY=-
    OUT="${OUT:-$ROOT/build/share}"
fi
OUT="${OUT:-$ROOT/build}"
if [[ -n "$NOTARY" && "$IDENTITY" != "Developer ID Application"* ]]; then
    echo "notarizing needs --sign 'Developer ID Application: …'" >&2; exit 2
fi

if [[ "$(xcode-select -p 2>/dev/null)" == *CommandLineTools* || -z "$(xcode-select -p 2>/dev/null)" ]]; then
    echo "Boopnook needs the full Xcode: the command line tools leave out a part of SwiftUI." >&2
    echo "Install Xcode, open it once, then: sudo xcode-select -s /Applications/Xcode.app" >&2
    exit 1
fi

# Keeps archive timestamps out of the output.
export ZERO_AR_DATE=1
ARCHS=(arm64)
(( UNIVERSAL )) && ARCHS=(arm64 x86_64)
MIN=14.0
# Library targets in dependency order. Keep in step with Package.swift.
TARGETS=(RimCore RimModules RimSystem RimShells)

mkdir -p "$OUT"
case "$TOOLCHAIN" in
    swiftpm)
        flags=(-c "$CONFIG")
        for arch in $ARCHS; do flags+=(--arch "$arch"); done
        swift build $flags --product Rim
        BINARY="$(swift build $flags --show-bin-path)/Rim"
        ;;
    swiftc)
        SDK="$(xcrun --show-sdk-path)"
        if [[ $CONFIG == release ]]; then
            opts=(-O -whole-module-optimization)
        else
            opts=(-Onone -D RIM_DEBUG_HOOKS)
        fi
        slices=()
        for arch in $ARCHS; do
            obj="$OUT/obj/$CONFIG-$arch"
            rm -rf "$obj"; mkdir -p "$obj"
            common=(-swift-version 6 -sdk "$SDK" -target "$arch-apple-macosx$MIN" -I "$obj"
                    -I "$ROOT/Sources/RimRealtime/include" $opts)
            echo "▸ RimRealtime ($arch)"
            xcrun clang -c -O2 -std=c11 -isysroot "$SDK" -target "$arch-apple-macosx$MIN" \
                -I Sources/RimRealtime/include -o "$obj/rim_render.o" Sources/RimRealtime/rim_render.c
            xcrun ar rcs "$obj/libRimRealtime.a" "$obj/rim_render.o"
            libs=(-lRimRealtime)
            for target in $TARGETS; do
                echo "▸ $target ($arch)"
                swiftc $common -parse-as-library -static -emit-library -emit-module \
                    -module-name "$target" -emit-module-path "$obj/$target.swiftmodule" \
                    -o "$obj/lib$target.a" Sources/$target/*.swift
                libs=("-l$target" $libs)
            done
            echo "▸ Rim ($arch)"
            swiftc $common -module-name Rim -L "$obj" $libs -o "$obj/Rim" Sources/Rim/*.swift
            slices+=("$obj/Rim")
        done
        BINARY="$OUT/obj/Rim-$CONFIG"
        lipo -create $slices -output "$BINARY"
        ;;
    *) echo "unknown toolchain: $TOOLCHAIN" >&2; exit 2 ;;
esac

APP="$OUT/Boopnook.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/Boopnook"
# Names of functions are over half of a release build and only a debugger reads them.
[[ $CONFIG == release ]] && strip -rSTx "$APP/Contents/MacOS/Boopnook"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
VERSION="$(<VERSION)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" \
    -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# The now-playing helper is loaded into /usr/bin/perl, whose Apple Silicon
# slice is arm64e, so it is built for that and not for arm64.
mkdir -p "$APP/Contents/Frameworks"
HELPER="$APP/Contents/Frameworks/librimmedia.dylib"
helper_archs=(-arch arm64e)
(( UNIVERSAL )) && helper_archs+=(-arch x86_64)
xcrun clang -dynamiclib -fobjc-arc -O2 $helper_archs -mmacosx-version-min=$MIN \
    -install_name @rpath/librimmedia.dylib \
    -framework Foundation -framework ImageIO -framework CoreGraphics -o "$HELPER" Helpers/rim_media.m
# Without a name of its own it would carry the folder it was built in.
[[ $CONFIG == release ]] && strip -x "$HELPER"

sign=(--force --sign "$IDENTITY")
if [[ "$IDENTITY" == "Developer ID Application"* ]]; then
    sign+=(--options runtime --timestamp --entitlements "$ROOT/Resources/Rim.entitlements")
fi
codesign $sign "$HELPER"
codesign $sign "$APP"
codesign --verify --strict "$APP"

if (( SHARE )); then
    # grep and not strings, which passes over load commands and signatures.
    names=("$HOME" "$ROOT" "${OUT:a}")
    [[ "$IDENTITY" == - ]] && names+=("$(id -F)" "$(git config user.name || true)" "$(git config user.email || true)")
    for name in $names; do
        [[ -n "$name" ]] || continue
        if found="$(grep -rlaiF -- "$name" "$APP")"; then
            echo "not shared: something personal is in" >&2; echo "$found" >&2; exit 1
        fi
    done
fi

if [[ -n "$NOTARY" ]]; then
    ZIP="$OUT/Boopnook.zip"
    ditto -c -k --keepParent "$APP" "$ZIP"
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY" --wait
    xcrun stapler staple "$APP"
    ditto -c -k --keepParent "$APP" "$ZIP"
fi
if (( SHARE )); then
    [[ -n "$NOTARY" ]] && rm -f "$OUT/Boopnook.zip"
    ZIP="$OUT/Boopnook-$VERSION.zip"
    rm -f "$ZIP"
    ditto -c -k --norsrc --noextattr --noacl --keepParent "$APP" "$ZIP"
    echo "✓ $ZIP"
    shasum -a 256 "$ZIP" | cut -d' ' -f1
fi
echo "✓ $APP ($CONFIG, $TOOLCHAIN, ${ARCHS[*]})"
