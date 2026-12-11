#!/usr/bin/env bash
set -euo pipefail

[[ "$GITHUB_REPOSITORY" == torkel-hoge/FlashSpace ]]
[[ "$CANDIDATE_SHA" =~ ^[0-9a-f]{40}$ ]]
[[ "$GITHUB_RUN_NUMBER" =~ ^[1-9][0-9]*$ ]]
: "${SPARKLE_PRIVATE_KEY:?Configure the Sparkle signing secret for the fork}"

short_sha=${CANDIDATE_SHA:0:12}
build_number=$((1000 + GITHUB_RUN_NUMBER))
tag="custom-$build_number-$short_sha"
archive="FlashSpace-Fork-macOS-arm64-$short_sha.zip"
publish_dir="$RUNNER_TEMP/binaries"
archive_path="$publish_dir/$archive"
feed_path="$publish_dir/appcast.xml"
feed_ref=refs/heads/updates

feed_parent=
if git ls-remote --exit-code origin "$feed_ref" > "$RUNNER_TEMP/feed-ref"; then
    git fetch --no-tags origin "$feed_ref"
    feed_parent=$(git rev-parse FETCH_HEAD)
    git show 'FETCH_HEAD:appcast.xml' > "$RUNNER_TEMP/previous-appcast.xml"
    previous_version=$(xmllint --xpath 'string(//*[local-name()="version"])' "$RUNNER_TEMP/previous-appcast.xml")
    [[ "$previous_version" =~ ^[0-9]+$ ]]
    if (( previous_version >= build_number )); then
        echo "The update feed already has build $previous_version."
        exit 0
    fi
else
    status=$?
    [[ "$status" == 2 ]] || exit "$status"
fi

source_tip=$(git ls-remote origin refs/heads/custom | cut -f 1)
if [[ "$source_tip" != "$GITHUB_SHA" && "$source_tip" != "$CANDIDATE_SHA" ]]; then
    echo "::error::custom advanced while this run was building. The newer branch was left intact."
    exit 1
fi

if [[ "$CANDIDATE_SHA" != "$GITHUB_SHA" ]]; then
    git fetch "$RUNNER_TEMP/candidate/candidate.bundle" sync-candidate
    test "$(git rev-parse FETCH_HEAD)" = "$CANDIDATE_SHA"
    git merge-base --is-ancestor "$GITHUB_SHA" "$CANDIDATE_SHA"
fi

unzip -p "$archive_path" LICENSE >/dev/null
unzip -p "$archive_path" Third-Party-Notices/Sources.txt >/dev/null
unzip -p "$archive_path" FlashSpace-Fork.app/Contents/Resources/Third-Party-Notices/Sources.txt >/dev/null
unzip -p "$archive_path" FlashSpace-Fork.app/Contents/Info.plist > "$RUNNER_TEMP/fork-app-info.plist"
plist="$RUNNER_TEMP/fork-app-info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")" = "$build_number"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = local.flashspace.monitor-move
marketing_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")
[[ "$marketing_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]

mkdir "$RUNNER_TEMP/sparkle"
sparkle_archive="$RUNNER_TEMP/Sparkle-2.10.0.tar.xz"
curl --fail --silent --show-error --location --retry 3 \
    -o "$sparkle_archive" 'https://github.com/sparkle-project/Sparkle/releases/download/2.10.0/Sparkle-2.10.0.tar.xz'
printf '%s  %s\n' 'c2bf58aa8387266ac179357b1415d6f2635f044da8be41042af32425dae6da0c' "$sparkle_archive" |
    shasum -a 256 -c -
tar -xf "$sparkle_archive" -C "$RUNNER_TEMP/sparkle" bin/sign_update
sign_update="$RUNNER_TEMP/sparkle/bin/sign_update"

signature=$(printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$sign_update" --ed-key-file - -p "$archive_path")
[[ "$signature" =~ ^[A-Za-z0-9+/]{86}==$ ]]
printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$sign_update" --verify --ed-key-file - "$archive_path" "$signature"

archive_size=$(stat -f %z "$archive_path")
release_url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/releases"
cat > "$feed_path" <<APPCAST
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>FlashSpace Fork updates</title>
    <link>$release_url</link>
    <sparkle:bundleIdentifier>local.flashspace.monitor-move</sparkle:bundleIdentifier>
    <item>
      <title>FlashSpace Fork $marketing_version ($short_sha)</title>
      <link>$release_url/tag/$tag</link>
      <sparkle:version>$build_number</sparkle:version>
      <sparkle:shortVersionString>$marketing_version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="$release_url/download/$tag/$archive"
                 sparkle:edSignature="$signature" length="$archive_size" type="application/octet-stream" />
    </item>
  </channel>
</rss>
APPCAST
printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$sign_update" --ed-key-file - "$feed_path"
printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$sign_update" --verify --ed-key-file - "$feed_path"
unset SPARKLE_PRIVATE_KEY
xmllint --noout "$feed_path"
(cd "$publish_dir" && shasum -a 256 "$archive" > "$archive.sha256")

if [[ "$CANDIDATE_SHA" != "$GITHUB_SHA" && "$source_tip" != "$CANDIDATE_SHA" ]]; then
    git push origin "$CANDIDATE_SHA:refs/heads/custom"
fi

notes="$RUNNER_TEMP/release-notes.md"
{
    printf 'Apple Silicon build of FlashSpace Fork %s at `%s`.\n\n' "$marketing_version" "$CANDIDATE_SHA"
    if [[ -n "$UPSTREAM_TAG" ]]; then
        printf 'Includes upstream FlashSpace %s.\n\n' "$UPSTREAM_TAG"
    fi
    source_url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY"
    source_date=$(git show -s --format=%cs "$CANDIDATE_SHA")
    printf '### Source and license\n\n'
    printf 'This is a modified build of [upstream FlashSpace](https://github.com/wojciech-kulik/FlashSpace), distributed under the [GNU GPL v3.0](%s/blob/%s/LICENSE). Fork changes through %s.\n\n' "$source_url" "$tag" "$source_date"
    printf '[Download the source for this exact tag](%s/archive/refs/tags/%s.zip) or [browse it](%s/tree/%s). The app ZIP includes the GPL and third-party notices.\n\n' "$source_url" "$tag" "$source_url" "$tag"
    printf 'Sparkle verifies the update archive with the fork signing key. The app uses an ad hoc signature and has not been notarized by Apple.\n'
} > "$notes"
if gh release view "$tag" >/dev/null 2>&1; then
    gh release upload "$tag" "$archive_path" "$archive_path.sha256" --clobber
    gh release edit "$tag" --notes-file "$notes"
else
    gh release create "$tag" "$archive_path" "$archive_path.sha256" \
        --target "$CANDIDATE_SHA" --prerelease --latest=false \
        --title "FlashSpace Fork $marketing_version ($short_sha)" --notes-file "$notes"
fi

blob=$(git hash-object -w "$feed_path")
tree=$(printf '100644 blob %s\tappcast.xml\n' "$blob" | git mktree)
commit_args=("$tree")
if [[ -n "$feed_parent" ]]; then
    commit_args+=(-p "$feed_parent")
fi
commit=$(git -c user.name='github-actions[bot]' \
    -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
    commit-tree "${commit_args[@]}" -m "Publish Sparkle build $build_number")
git push origin "$commit:$feed_ref"
printf '[Published build %s](%s/tag/%s)\n' "$build_number" "$release_url" "$tag" >> "$GITHUB_STEP_SUMMARY"
