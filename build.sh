#!/bin/sh
# Собирает Okno.app рядом со скриптом.
set -e
cd "$(dirname "$0")"
[ -d Engine/3d ] || sh get-engine.sh
[ -d Engine/tools ] || sh build-tools.sh
swift build -c release
version=$(cat VERSION)
app=${1:-Okno.app}
# Проверочная сборка: своё имя и своя схема адресов, чтобы не мешать основной.
id=${2:-okno}
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
[ "$id" = okno ] && name=Okno suffix= || name=$id suffix=" ($id)"
cp .build/release/Okno "$app/Contents/MacOS/Okno"
mkdir -p "$app/Contents/Resources"
cp .build/release/OknoLauncher "$app/Contents/Resources/OknoLauncher"
cp -R Sources/OknoCore/Guest "$app/Contents/Resources/Guest"
cp -R drivers "$app/Contents/Resources/drivers"
[ -f AppIcon.icns ] || swift make-icon.swift
[ -f StartIcon.icns ] || swift make-icon.swift StartIcon
cp AppIcon.icns "$app/Contents/Resources/"
# Английский для всех систем, кроме русских. Русский словарь — те же ключи: без него macOS взяла бы английский.
cp -R Localization/en.lproj Localization/ru.lproj "$app/Contents/Resources/"
sed -E 's/^("([^"\\]|\\.)*") = .*$/\1 = \1;/' Localization/en.lproj/Localizable.strings > "$app/Contents/Resources/ru.lproj/Localizable.strings"
sed -E 's/^("([^"\\]|\\.)*") = .*$/\1 = \1;/' Localization/en.lproj/AppShortcuts.strings > "$app/Contents/Resources/ru.lproj/AppShortcuts.strings"
[ "$id" = okno ] || echo "\"Open in Windows$suffix\" = \"Открыть в Windows$suffix\";" > "$app/Contents/Resources/ru.lproj/ServicesMenu.strings"
plutil -lint -s "$app"/Contents/Resources/*.lproj/*.strings
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Okno</string>
<key>CFBundleIdentifier</key><string>local.$id.app</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleDisplayName</key><string>Okno</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSExceptionDomains</key><dict><key>dl.delivery.mp.microsoft.com</key><dict><key>NSExceptionAllowsInsecureHTTPLoads</key><true/></dict></dict></dict>
<key>NSDesktopFolderUsageDescription</key><string>To open your Desktop folder in Windows.</string>
<key>NSDocumentsFolderUsageDescription</key><string>To open your Documents folder in Windows.</string>
<key>NSDownloadsFolderUsageDescription</key><string>To open your Downloads folder in Windows.</string>
<key>NSMicrophoneUsageDescription</key><string>To use the microphone in the virtual machine.</string>
<key>NSRemovableVolumesUsageDescription</key><string>To show USB drives in Windows.</string>
<key>NSFaceIDUsageDescription</key><string>To open a protected Windows machine.</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>Okno</string><key>CFBundleURLSchemes</key><array><string>$id</string></array></dict></array>
<key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>Windows Program</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>CFBundleTypeExtensions</key><array><string>exe</string><string>msi</string></array></dict></array>
<key>NSServices</key><array><dict><key>NSMenuItem</key><dict><key>default</key><string>Open in Windows$suffix</string></dict><key>NSMessage</key><string>openInWindows</string><key>NSPortName</key><string>$name</string><key>NSSendFileTypes</key><array><string>public.item</string></array><key>NSRequiredContext</key><dict/></dict></array>
</dict></plist>
P
# Описание команд для «Команд», Spotlight и Siri. Xcode делает его сам, а при сборке через SwiftPM его нет.
sh build-intents.sh "$app/Contents/Resources"
# Значок «Пуск» для Dock.
start="$app/Contents/Resources/Start.app/Contents"
mkdir -p "$start/MacOS" "$start/Resources"
cp .build/release/OknoStart "$start/MacOS/OknoStart"
cp StartIcon.icns "$start/Resources/"
mkdir "$start/Resources/en.lproj" "$start/Resources/ru.lproj"
echo '"CFBundleName" = "Start"; "CFBundleDisplayName" = "Start";' > "$start/Resources/en.lproj/InfoPlist.strings"
echo '"CFBundleName" = "Пуск"; "CFBundleDisplayName" = "Пуск";' > "$start/Resources/ru.lproj/InfoPlist.strings"
cat > "$start/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>OknoStart</string>
<key>CFBundleIdentifier</key><string>local.$id.start</string>
<key>CFBundleIconFile</key><string>StartIcon</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSHasLocalizedDisplayName</key><true/>
<key>CFBundleName</key><string>Start</string>
<key>CFBundleDisplayName</key><string>Start</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
# Постоянная подпись: с ней macOS помнит разрешения и после обновлений. Без сертификата подпись разовая.
# OKNO_IDENTITY=- нужна для выпуска: в сертификате разработчика записана почта владельца.
identity=${OKNO_IDENTITY:-$(security find-identity -v -p codesigning | grep "Apple Development" | grep -v REVOKED | awk 'NR==1{print $2}')}
identity=${identity:--}
clang -O2 -Wall -fblocks -arch arm64 -mmacosx-version-min=14.0 -framework vmnet Engine/net/okno-net.c -o .build/okno-net
mkdir -p "$app/Contents/Resources/Engine"
cp .build/okno-net "$app/Contents/Resources/Engine/"
if [ -d Engine/3d ]; then
  mkdir -p "$app/Contents/Resources/Engine"
  cp -Rc Engine/3d "$app/Contents/Resources/Engine/3d"   # подписи движка уже внутри
fi
cp -Rc Engine/tools "$app/Contents/Resources/Engine/tools"   # smbd, pdbedit, wimlib-imagex
cp LICENSE THIRD-PARTY.md "$app/Contents/Resources/"
cp licenses/* "$app/Contents/Resources/Engine/3d/licenses/"
# Отладочные записи содержат пути этого компьютера.
strip -S "$app/Contents/MacOS/Okno" "$app/Contents/Resources/OknoLauncher" "$start/MacOS/OknoStart"
codesign --force --sign "$identity" "$app/Contents/Resources/OknoLauncher"
codesign --force --sign "$identity" "$app/Contents/Resources/Start.app"
codesign --force --sign "$identity" "$app"
echo "Готово: $PWD/$app"
