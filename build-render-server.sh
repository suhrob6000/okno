#!/bin/sh
# Собирает render-server (рисует графику Windows на видеокарте Mac) из исходников UTM 5.0.9 с заплатками из Engine/render-server.
# Нужны Xcode Command Line Tools, meson и ninja. Контрольные суммы проверяются. Занимает меньше минуты.
# build-render-server.sh <куда положить>
set -eu
cd "$(dirname "$0")"
root=$PWD out=${1:-Engine/3d/bin/render-server}
case "$out" in /*) ;; *) out=$PWD/$out;; esac
for tool in meson ninja; do command -v $tool >/dev/null || { echo "Нужен $tool: brew install meson ninja" >&2; exit 1; }; done
cache=${OKNO_CACHE:-$PWD/.cache}
mkdir -p "$cache"
fetch() {   # репозиторий, коммит, сумма, владелец
  file="$cache/$1-$2.tar.gz"
  ok() { [ -f "$file" ] && [ "$(shasum -a 256 < "$file" | cut -c1-64)" = "$3" ]; }
  if ! ok "$@"; then
    echo "Скачиваю $1…"
    curl -fL --no-progress-meter --retry 4 --retry-all-errors -o "$file" "https://github.com/${4:-utmapp}/$1/archive/$2.tar.gz"
    ok "$@" || { rm -f "$file"; echo "Контрольная сумма $1 не совпала" >&2; exit 1; }
  fi
  mkdir "$work/$1"
  tar xf "$file" -C "$work/$1" --strip-components 1
}
# Сборка идёт в папке без пробелов: пути попадают в pkg-config.
work=$(mktemp -d /private/tmp/okno-render.XXXXXX)
trap 'rm -rf "$work"' EXIT
fetch virglrenderer dd0652b13e589c4c124ea79123a3adcd85173f4f 9019a8461f12c0e2c6d33d83e16cc47da759ea66175bb1e01232e84044b42231
fetch libepoxy bf98587477fe68d07b93319ece7b40a7d0e2eabe ea784095dae75234f30a90ddd7f7acb13e8779474d64b6f3aac8d6b0e9a052e8
# Описания D3D без кода. Этот коммит назван в исходниках virglrenderer; кладём его сами, чтобы meson ничего не скачивал без проверки.
fetch directx-native 942bd55dc51c06ec6b905bbf64ebab8e913aed43 628bc8bf1a3d6ccf50c629788ecc9c64ff1e77271f54e285f5fd3c47f81369e4 osy
mv "$work/directx-native" "$work/virglrenderer/subprojects/"
for patch in "$root"/Engine/render-server/*.patch; do patch -s -p1 -d "$work/virglrenderer" < "$patch"; done

export PYTHONPATH="$root/Engine/render-server" PYTHONDONTWRITEBYTECODE=1 MACOSX_DEPLOYMENT_TARGET=14.0
flags="-arch arm64 -mmacosx-version-min=14.0 -ffile-prefix-map=$work=."
run() { "$@" > "$work/log" 2>&1 || { tail -40 "$work/log" >&2; echo "render-server не собрался" >&2; exit 1; }; }
# libepoxy нужна только ради заголовков и сборки; готовый render-server с ней не связан.
run meson setup "$work/epoxy" "$work/libepoxy" --buildtype=release -Dtests=false -Dglx=no -Degl=no -Dx11=false
run ninja -C "$work/epoxy"
mkdir "$work/pc"
cat > "$work/pc/epoxy.pc" <<P
Name: epoxy
Description: epoxy
Version: 1.5.11
epoxy_has_egl=0
epoxy_has_glx=0
Cflags: -I$work/libepoxy/include -I$work/epoxy/include
Libs: $work/epoxy/src/libepoxy.dylib
P
export PKG_CONFIG_PATH="$work/pc"
run meson setup "$work/build" "$work/virglrenderer" --wrap-mode=nodownload --buildtype=release -Dtests=false -Dvenus=true -Dvulkan-dload=true -Dneptune=true \
  -Drender-server-mode=process "-Dc_args=$flags" "-Dc_link_args=-arch arm64 -mmacosx-version-min=14.0 -Wl,-dead_strip_dylibs"
# pipe2 появилась в macOS 27, а Okno работает с macOS 14.
sed -i '' '/HAVE_PIPE2/d' "$work/build/config.h"
run ninja -C "$work/build" server/virgl_render_server

server="$work/build/server/virgl_render_server"
strip -S "$server"
if otool -L "$server" | sed 1d | grep -v '^	/usr/lib/\|^	/System/'; then echo "render-server зависит от чужих библиотек" >&2; exit 1; fi
[ "$(vtool -show-build "$server" | awk '$1=="minos"{print $2}')" = 14.0 ] || { echo "render-server собран не для macOS 14" >&2; exit 1; }
codesign --force -s - "$server" 2>/dev/null
mkdir -p "$(dirname "$out")"
mv -f "$server" "$out"
