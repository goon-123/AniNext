#!/usr/bin/env bash
# Puts llama.cpp, which runs the models people download for page translation, in
# build/llama/llama.framework: the project's own iPhone build, pinned. It has nothing for
# the simulator, where the app is built without it.
set -euo pipefail
cd "$(dirname "$0")/.."
tag=b13568
sha=e696af440ed8f72b24a467b128c8cbd7fc081f4343f5ed44da37998410a91cdf
out=build/llama
[[ "$(cat "$out/.tag" 2>/dev/null)" == "$tag" ]] && exit 0
rm -rf "$out"; mkdir -p "$out"
curl --proto '=https' --tlsv1.2 -fsSL --retry 4 --retry-all-errors --max-time 300 \
  "https://github.com/ggml-org/llama.cpp/releases/download/$tag/llama-$tag-xcframework.zip" -o "$out/llama.zip"
echo "$sha  $out/llama.zip" | shasum -a 256 -c -
unzip -qo "$out/llama.zip" 'build-apple/llama.xcframework/ios-arm64/llama.framework/*' -d "$out"
mv "$out/build-apple/llama.xcframework/ios-arm64/llama.framework" "$out/llama.framework"
rm -rf "$out/build-apple" "$out/llama.zip"
echo "$tag" > "$out/.tag"
