#!/bin/sh
# Проверяет переводы: какие русские строки не переводятся, каких нет в английском словаре, где не сошлись подстановки.
set -eu
cd "$(dirname "$0")"
root=$PWD dir=$PWD/.build/strings
rm -rf "$dir"; mkdir -p "$dir"
# Компилятор сам выписывает строки, которые программа будет искать в словаре.
for target in OknoCore Okno; do
  mkdir "$dir/$target"
  (cd "$dir/$target" && find "$root/Sources/$target" -name '*.swift' -print0 | xargs -0 swiftc -c -parse-as-library -swift-version 5 \
    -target arm64-apple-macosx14.0 -sdk "$(xcrun --show-sdk-path)" -module-name "$target" -I "$dir" \
    -emit-module -emit-module-path "$dir/$target.swiftmodule" -emit-localized-strings -emit-localized-strings-path "$dir/$target")
done
exec python3 -I check-strings.py "$dir"
