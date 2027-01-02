#!/usr/bin/env bash
# Puts the engine for Cloudstream extensions in build/cloudstream: the files of SkyStream's
# cs3_engine (GPL-3.0) at one pinned commit, each checked against scripts/cloudstream-engine.sha256.
# Nothing of it is in AniNext's repository. Its simulator part needs an Apple silicon Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
commit=3bdce7562ede2b291d06ce46556d22bb220b92a8
sums="$PWD/scripts/cloudstream-engine.sha256"
out=build/cloudstream
mark="$commit $(shasum -a 256 "$sums" | cut -d ' ' -f 1)"
[[ "$(cat "$out/.tag" 2>/dev/null)" == "$mark" ]] && exit 0
rm -rf "$out"; mkdir -p "$out/source"
git -C "$out/source" init -q
git -C "$out/source" config core.autocrlf false
git -C "$out/source" remote add origin https://github.com/akashdh11/skystream
git -C "$out/source" sparse-checkout set --no-cone /packages/cs3_engine/assets/engine/ /packages/cs3_engine/ios/Frameworks/
for attempt in 1 2 3 4; do
  git -C "$out/source" fetch -q --depth 1 --filter=blob:none origin "$commit" && git -C "$out/source" -c advice.detachedHead=false checkout -q "$commit" && break
  [[ $attempt == 4 ]] && exit 1
  sleep $((attempt * 5))
done
(cd "$out/source/packages/cs3_engine" && shasum -a 256 --quiet -c "$sums")
mv "$out/source/packages/cs3_engine/assets/engine" "$out/engine"
mv "$out/source/packages/cs3_engine/ios/Frameworks/OpenJDKRuntime.xcframework" "$out/OpenJDKRuntime.xcframework"
rm -rf "$out/source"
echo "$mark" > "$out/.tag"
