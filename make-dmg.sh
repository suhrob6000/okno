#!/bin/sh
# Собирает установщик Okno-<версия>.dmg: окно, где Okno перетаскивают в «Программы».
# sh make-dmg.sh [папка] — по умолчанию dist.
set -eu
cd "$(dirname "$0")"
version=$(cat VERSION)
out=${1:-dist}
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp" "$out/.build.app"' EXIT
OKNO_IDENTITY=${OKNO_IDENTITY:--} sh build.sh "$out/.build.app"
if grep -rlaF "$HOME" "$out/.build.app"; then echo "В сборке остались пути этого компьютера" >&2; exit 1; fi
mv "$out/.build.app" "$tmp/Okno.app"
# «Applications» понятно на любом языке; на фоне подписи на двух языках. Имя записано и в installer/DS_Store.
ln -s /Applications "$tmp/Applications"
# Вид окна: фон и записанная Finder раскладка (она привязана к имени тома «Okno»).
mkdir "$tmp/.background"
swift installer/background.swift "$tmp/.background"
cp installer/DS_Store "$tmp/.DS_Store"
rm -f "$out/Okno-$version.dmg"
# Размер задан явно: по разрежённому файлу прошивки hdiutil считает его слишком маленьким.
size=$(($(du -Amsx "$tmp" | cut -f1) + 60))
hdiutil create -quiet -volname Okno -srcfolder "$tmp" -fs HFS+ -size "${size}m" -format ULFO "$out/Okno-$version.dmg" || { echo "Не удалось создать образ" >&2; exit 1; }
(cd "$out" && shasum -a 256 "Okno-$version.dmg" | tee "Okno-$version.dmg.sha256")
# GPL: исходники программ, которые собраны вместе с Okno, выкладываем рядом с установщиком.
if ls .cache/samba-*.tar.gz >/dev/null 2>&1; then
  sed -n 's/^fetch \([^ ]*\) .*/.cache\/\1/p' build-tools.sh | xargs tar cf "$out/okno-tools-sources.tar" build-tools.sh
fi
