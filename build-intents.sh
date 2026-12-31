#!/bin/sh
# Готовит Metadata.appintents: по нему macOS узнаёт о командах Okno. build-intents.sh <папка Resources>
set -eu
cd "$(dirname "$0")"
root=$PWD out=$1 dir=$PWD/.build/intents
case "$out" in /*) ;; *) out=$PWD/$out;; esac
sdk=$(xcrun --sdk macosx --show-sdk-path) target=arm64-apple-macosx14.0
rm -rf "$dir"; mkdir -p "$dir/core" "$dir/app"
echo '["AppIntent","EntityQuery","AppEntity","TransientEntity","AppEnum","AppShortcutProviding","AppShortcutsProvider","AnyResolverProviding","AppIntentsPackage","DynamicOptionsProvider"]' > "$dir/protocols.json"
swift="swiftc -c -parse-as-library -swift-version 5 -target $target"
(cd "$dir/core" && find "$root/Sources/OknoCore" -name '*.swift' -print0 | xargs -0 $swift -sdk "$sdk" -module-name OknoCore -emit-module -emit-module-path "$dir/OknoCore.swiftmodule")
find "$root/Sources/Okno" -name '*.swift' | sort > "$dir/sources"
(cd "$dir/app" && tr '\n' '\0' < "$dir/sources" | xargs -0 $swift -sdk "$sdk" -module-name Okno -I "$dir" -whole-module-optimization \
  -emit-const-values-path "$dir/Okno.swiftconstvalues" -Xfrontend -const-gather-protocols-file -Xfrontend "$dir/protocols.json" -o "$dir/app/Okno.o")
echo "$dir/Okno.swiftconstvalues" > "$dir/values"
xcrun appintentsmetadataprocessor --output "$out" --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" --module-name Okno --sdk-root "$sdk" \
  --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" --platform-family macOS --deployment-target 14.0 --target-triple $target \
  --source-file-list "$dir/sources" --swift-const-vals-list "$dir/values" --force > "$dir/log" 2>&1 || { cat "$dir/log" >&2; exit 1; }
[ -s "$out/Metadata.appintents/extract.actionsdata" ] || { cat "$dir/log" >&2; echo "Нет описания команд macOS" >&2; exit 1; }
