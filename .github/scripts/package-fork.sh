#!/usr/bin/env bash
set -euo pipefail

app=${1:?Pass the built app}
packages=${2:?Pass the Swift package checkouts directory}
archive=${3:?Pass the output ZIP path}
app_name=${app##*/}
root=$(git rev-parse --show-toplevel)
stage=$(mktemp -d "${TMPDIR:-/tmp}/flashspace-package.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT

notices="$stage/Third-Party-Notices"
mkdir "$notices"
cp "$root/LICENSE" "$stage/LICENSE"
cp "$root"/.github/licenses/*.txt "$notices/"
source_commit=$(git -C "$root" rev-parse HEAD)
source_date=$(git -C "$root" show -s --format=%cs "$source_commit")
manifest="$notices/Sources.txt"

cat > "$manifest" <<SOURCES
FlashSpace Fork is a modified build of FlashSpace by Wojciech Kulik.
Fork changes through $source_date. Distributed under the GNU GPL v3.0.
FlashSpace Fork source: https://github.com/torkel-hoge/FlashSpace/tree/$source_commit

Third-party source revisions used for this build
SOURCES

add_dependency() {
    local checkout=$1 name=$2 license=$3 url=$4 revision
    revision=$(git -C "$checkout" rev-parse HEAD)
    cp "$checkout/$license" "$notices/$name.txt"
    printf '%s: %s/tree/%s\n' "$name" "$url" "$revision" >> "$manifest"
}

add_dependency "$packages/KeyboardShortcuts" KeyboardShortcuts license https://github.com/wojciech-kulik/KeyboardShortcuts
add_dependency "$packages/Sparkle" Sparkle LICENSE https://github.com/sparkle-project/Sparkle
add_dependency "$packages/SymbolPicker" SymbolPicker LICENSE https://github.com/xnth97/SymbolPicker
add_dependency "$packages/TOMLKit" TOMLKit LICENSE https://github.com/LebJe/TOMLKit
add_dependency "$packages/Yams" Yams LICENSE https://github.com/jpsim/Yams
add_dependency "$root/FlashSpaceCLI/.build/checkouts/swift-argument-parser" Swift-Argument-Parser LICENSE.txt \
    https://github.com/apple/swift-argument-parser

cat >> "$manifest" <<'SOURCES'
LibYAML is included in the Yams checkout under Sources/CYaml.
toml++ and the UTF-8 decoder are included in the TOMLKit checkout under Sources/CTOML.
Sparkle's license includes its bundled components.
SOURCES

ditto "$app" "$stage/$app_name"
resources="$stage/$app_name/Contents/Resources"
cp "$stage/LICENSE" "$resources/LICENSE"
ditto "$notices" "$resources/Third-Party-Notices"
# Adding resources changes the outer seal. Keep nested signatures and the app's metadata.
codesign --force --sign - --timestamp=none --preserve-metadata=identifier,entitlements,flags,runtime "$stage/$app_name"
codesign --verify --deep --strict "$stage/$app_name"

ditto -c -k --sequesterRsrc "$stage" "$archive"
unzip -tq "$archive"
