#!/bin/sh
# Собирает установщик dist/Okno-<версия>.dmg: окно, где Okno перетаскивают в «Программы».
set -eu
cd "$(dirname "$0")"
version=$(cat VERSION)
mkdir -p dist
tmp=$(mktemp -d)
trap 'rm -rf "$tmp" "dist/.build.app"' EXIT
OKNO_IDENTITY=${OKNO_IDENTITY:--} sh build.sh dist/.build.app
if grep -rlaF "$HOME" dist/.build.app; then echo "В сборке остались пути этого компьютера" >&2; exit 1; fi
mv dist/.build.app "$tmp/Okno.app"
ln -s /Applications "$tmp/Программы"
# Вид окна: фон и записанная Finder раскладка (она привязана к имени тома «Okno»).
mkdir "$tmp/.background"
swift installer/background.swift "$tmp/.background"
cp installer/DS_Store "$tmp/.DS_Store"
rm -f "dist/Okno-$version.dmg"
# Размер задан явно: по разрежённому файлу прошивки hdiutil считает его слишком маленьким.
size=$(($(du -Amsx "$tmp" | cut -f1) + 60))
hdiutil create -quiet -volname Okno -srcfolder "$tmp" -fs HFS+ -size "${size}m" -format ULFO "dist/Okno-$version.dmg" || { echo "Не удалось создать образ" >&2; exit 1; }
(cd dist && shasum -a 256 "Okno-$version.dmg" | tee "Okno-$version.dmg.sha256")
