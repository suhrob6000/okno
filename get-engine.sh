#!/bin/sh
# Собирает Engine/3d из официальных выпусков UTM и viogpu-wddm. Контрольные суммы проверяются.
set -eu
cd "$(dirname "$0")"
utm=5.0.9 utm_sum=607c3b7eb4ad856163c433232237dfa17a42bf2492d2e8d4b7971aebad2e6b17
gpu=0.6 gpu_sum=723131a1d0a8b7f01037b7efe3b6ac7b90f034734460885fba0edd7d8c75425f
frameworks="EGL GLESv2 crypto.1.1 dxmt-native epoxy.0 ffi.8 gio-2.0.0 glib-2.0.0 gmodule-2.0.0 gobject-2.0.0 gstapp-1.0.0 gstbase-1.0.0 gstreamer-1.0.0 iconv.2 intl.8 jpeg.62 opus.0 pixman-1.0 qemu-aarch64-softmmu qemu-img slirp.0 spice-server.1 ssl.1.1 usb-1.0.0 usbredirparser.1 virglrenderer.1 vulkan.1 vulkan_kosmickrisp zstd.1 "

cache=${OKNO_CACHE:-$PWD/.cache}
mkdir -p "$cache"
fetch() {   # файл, адрес, сумма
  if [ ! -f "$cache/$1" ] || [ "$(shasum -a 256 < "$cache/$1" | cut -c1-64)" != "$3" ]; then
    echo "Скачиваю $1…"
    curl -fL --retry 4 --retry-all-errors -o "$cache/$1" "$2"
    [ "$(shasum -a 256 < "$cache/$1" | cut -c1-64)" = "$3" ] || { rm -f "$cache/$1"; echo "Контрольная сумма $1 не совпала" >&2; exit 1; }
  fi
}
fetch "UTM-$utm.dmg" "https://github.com/utmapp/UTM/releases/download/v$utm/UTM.dmg" "$utm_sum"
fetch "viogpu3d-$gpu.zip" "https://github.com/utmapp/viogpu-wddm/releases/download/v$gpu/viogpu3d-arm64x-signed.zip" "$gpu_sum"

tmp=$(mktemp -d) out=Engine/3d.new
trap 'hdiutil detach -quiet -force "$tmp/mnt" 2>/dev/null || true; rm -rf "$tmp"' EXIT
mkdir "$tmp/mnt"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$tmp/mnt" "$cache/UTM-$utm.dmg"
app="$tmp/mnt/UTM.app/Contents"
rm -rf "$out"
mkdir -p "$out/bin" "$out/share" "$out/Frameworks" "$out/driver" "$out/licenses"

for name in $frameworks; do
  cp -R "$app/Frameworks/$name.framework" "$out/Frameworks/"
  file="$out/Frameworks/$name.framework/Versions/A/$name"
  if lipo "$file" -thin arm64 -output "$file.thin" 2>/dev/null; then mv "$file.thin" "$file"; fi
  if [ $name = vulkan_kosmickrisp ]; then
    # Свой драйвер вместо файла из UTM: в нём есть каркасный режим.
    sh build-kosmickrisp.sh "$file"
    install_name_tool -id @rpath/vulkan_kosmickrisp.framework/Versions/A/vulkan_kosmickrisp "$file" 2>/dev/null
  fi
  codesign --force -s - "$out/Frameworks/$name.framework" 2>/dev/null
done
mkdir "$out/share/vulkan"
cat > "$out/share/vulkan/kosmickrisp.json" <<J
{"file_format_version": "1.0.1", "ICD": {"library_path": "../../Frameworks/vulkan_kosmickrisp.framework/Versions/A/vulkan_kosmickrisp", "api_version": "1.4.363"}}
J

# Отдельный процесс, который рисует на видеокарте Mac. Из выпуска UTM не берём: в нём у окон Windows пропадают надписи.
sh build-render-server.sh "$out/bin/render-server"
# Vulkan и OpenGL для Windows.
sh build-graphics.sh "$out/graphics"

clang -O2 -Wall -arch arm64 -mmacosx-version-min=14.0 Engine/launcher.c -o "$out/bin/qemu" -Wl,-rpath,@executable_path/../Frameworks
cp "$out/bin/qemu" "$out/bin/qemu-img"
codesign --force -s - "$out/bin/qemu-img" 2>/dev/null
codesign --force -s - --entitlements Engine/entitlements.plist "$out/bin/qemu" 2>/dev/null

cp "$app/Resources/qemu/edk2-aarch64-code.fd" "$app/Resources/qemu/edk2-arm-vars.fd" "$app/Resources/qemu/vgabios-ramfb.bin" "$out/share/"
# В UTM шаблон переменных прошивки сжат, а Okno подключает его как обычный файл в 64 МБ.
if "$out/bin/qemu-img" info "$out/share/edk2-arm-vars.fd" | grep -q 'file format: qcow2'; then
  "$out/bin/qemu-img" convert -f qcow2 -O raw "$out/share/edk2-arm-vars.fd" "$tmp/vars.fd"
  mv "$tmp/vars.fd" "$out/share/edk2-arm-vars.fd"
fi
[ "$(stat -f %z "$out/share/edk2-arm-vars.fd")" = 67108864 ] || { echo "Неизвестный формат прошивки" >&2; exit 1; }
cp -R "$app/Resources/qemu/keymaps" "$out/share/"
cp "$app/Resources/qemu/edk2-licenses.txt" "$out/licenses/"
unzip -qoj "$cache/viogpu3d-$gpu.zip" 'drivers/viogpu3d/*' -d "$out/driver"

rm -rf Engine/3d
mv "$out" Engine/3d
echo "Движок готов: $PWD/Engine/3d"
[ -d Engine/tools ] || sh build-tools.sh
