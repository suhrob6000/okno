#!/bin/sh
# Собирает для Windows прослойку Vulkan, Vulkan для 32-битных программ (Mesa Venus) и OpenGL поверх Vulkan (Mesa zink) в Engine/3d/graphics.
# Нужны Xcode Command Line Tools, meson и ninja. Контрольные суммы проверяются. Занимает 10–15 минут.
# build-graphics.sh [куда положить]
set -eu
cd "$(dirname "$0")"
root=$PWD out=${1:-Engine/3d/graphics}
case "$out" in /*) ;; *) out=$PWD/$out;; esac
for tool in meson ninja; do command -v $tool >/dev/null || { echo "Нужен $tool: brew install meson ninja" >&2; exit 1; }; done
cache=${OKNO_CACHE:-$PWD/.cache}
# Готовую сборку храним: повторно собираем, только если изменились исходники или этот сценарий.
stamp=$(find build-graphics.sh Engine/graphics Engine/venus -type f ! -name ".*" | LC_ALL=C sort | tr "\n" "\0" | xargs -0 cat | shasum -a 256 | cut -c1-16)
ready="$cache/graphics-$stamp"
if [ -f "$ready/done" ]; then
  rm -rf "$out"; mkdir -p "$out"; cp "$ready"/*.dll "$out/"; exit
fi
mkdir -p "$cache"
work=$(mktemp -d /private/tmp/okno-graphics.XXXXXX)
trap 'rm -rf "$work"' EXIT
fetch() {   # папка, файл, сумма, адрес
  ok() { [ -f "$cache/$2" ] && [ "$(shasum -a 256 < "$cache/$2" | cut -c1-64)" = "$3" ]; }
  for try in 1 2 3 4; do
    ok "$@" && break
    echo "Скачиваю $2…"
    curl -fL --no-progress-meter -C - --connect-timeout 15 --speed-limit 1000 --speed-time 40 -o "$cache/$2" "$4" || true
    ok "$@" && break
    # Целый, но не тот файл продолжать нельзя.
    [ $try = 2 ] && rm -f "$cache/$2"
  done
  ok "$@" || { echo "Не удалось скачать $2: контрольная сумма не совпала" >&2; exit 1; }
  mkdir "$work/$1"
  tar xf "$cache/$2" -C "$work/$1" --strip-components 1
}
pypi=https://files.pythonhosted.org/packages/source
fetch llvm llvm-mingw-20261215.tar.xz b4351e7d29b9b0a706802a29e9006b0c617e06608d8d781d521d463c783bf46c https://github.com/mstorsjo/llvm-mingw/releases/download/20261215/llvm-mingw-20261215-ucrt-macos-universal.tar.xz
fetch mesa mesa-26.3.3.tar.xz 36d5dd6f96244ceb3ab27e93cd20da63c8c57800151d032955d4d7adc81df025 https://archive.mesa3d.org/mesa-26.3.3.tar.xz
# Venus — те же исходники, из которых собран драйвер viogpu3d 0.6: в самом драйвере 32-битного файла нет.
venus=3eac9d327e dxg=5c28ebb4ead460c23ec5e87decb7d1af7285bb59
fetch venus mesa-guest-$venus.tar.gz 049a90b7450c92619847d9f169f4307df1e0917827f88adc516f6980c38b6fb5 https://codeload.github.com/utmapp/mesa/tar.gz/$venus
fetch dxg libdxg-$dxg.tar.gz f7223bd894c58ed72d36fe606ea45655f5a80e5062e6defc47f09ecfa87d89a5 https://codeload.github.com/microsoft/libdxg/tar.gz/$dxg
# Иначе meson берёт эти заголовки через git сам, а при сбое сети молча собирает без них.
fetch dxheaders directx-headers-1.618.1.tar.gz 92b8b06e3dce4e689eb2e1c8545c919d385b141314d30ef5adbad4bfdddf5eb3 https://codeload.github.com/microsoft/DirectX-Headers/tar.gz/refs/tags/v1.618.1
rm -rf "$work/venus/subprojects/DirectX-Headers-1.0"; mv "$work/dxheaders" "$work/venus/subprojects/DirectX-Headers-1.0"
fetch bison bison-3.8.2.tar.xz 9bba0214ccf7f1079c5d59210045227bcf619519840ebfa80cd3849cff5a5bf2 https://mirrors.kernel.org/gnu/bison/bison-3.8.2.tar.xz
fetch mako mako-1.4.3.tar.gz cd6537fe88d5fec315c55c2f8529bc4ce7a9a352ad7db3eeaa6a66e2dd4ec37a $pypi/m/mako/mako-1.4.3.tar.gz
fetch markupsafe markupsafe-3.0.4.tar.gz 2e9ad7dd851bf45fab9f75cbff4cb493fee9979e8d8c7c9c3ee119022518edd6 $pypi/m/markupsafe/markupsafe-3.0.4.tar.gz
fetch packaging packaging-26.4.tar.gz c4b671c41ddb9bf26e543c37723610d28fb6bf7affc4da17cf048d419d2c062a $pypi/p/packaging/packaging-26.4.tar.gz
fetch pyyaml pyyaml-6.0.5.tar.gz 0a4ff1cc504d5eb9d6b29df2b701379809d9a98a6d30c09a0ae135feb9b3b5f4 $pypi/p/pyyaml/pyyaml-6.0.5.tar.gz
for patch in mesa lines; do patch -s -p1 -d "$work/mesa" < Engine/graphics/$patch.patch; done
python3 -I Engine/venus/headers.py "$work/dxg/include/dxg" "$work/ddi"

run() { "$@" > "$work/log" 2>&1 || { grep -E 'error|ERROR' "$work/log" | tail -20 >&2; tail -20 "$work/log" >&2; echo "Не собралось: $*" >&2; exit 1; }; }
# Модули Python берём прямо из исходников: устанавливать их незачем.
mkdir "$work/python"
for module in "$work"/mako/mako "$work"/markupsafe/src/markupsafe "$work"/packaging/src/packaging "$work"/pyyaml/lib/yaml; do cp -R "$module" "$work/python/"; done
export PYTHONPATH="$work/python" PYTHONDONTWRITEBYTECODE=1
echo "Собираю bison…"   # тот, что в macOS, для Mesa слишком старый
(cd "$work/bison" && run ./configure --prefix="$work/bison-ready" --disable-nls && run make -j4 && run make install)
export PATH="$work/bison-ready/bin:$work/llvm/bin:$PATH"

mkdir "$work/out"
for pair in x64:x86_64 arm64:aarch64 x86:i686; do
  arch=${pair%%:*} cpu=${pair#*:}
  [ $arch = x86 ] && family=x86 || family=$cpu
  echo "Собираю OpenGL ($arch)…"
  cat > "$work/$arch.ini" <<I
[binaries]
c = '$cpu-w64-mingw32-clang'
cpp = '$cpu-w64-mingw32-clang++'
ar = '$cpu-w64-mingw32-ar'
strip = '$cpu-w64-mingw32-strip'
windres = '$cpu-w64-mingw32-windres'
[host_machine]
system = 'windows'
cpu_family = '$family'
cpu = '$cpu'
endian = 'little'
I
  # zlib для сборки скачивает meson и сам сверяет сумму, записанную в исходниках Mesa.
  run meson setup "$work/$arch" "$work/mesa" --cross-file "$work/$arch.ini" --buildtype=release --default-library=static \
    -Dllvm=disabled -Dgallium-drivers=zink -Dvulkan-drivers= -Dplatforms=windows -Dopengl=true -Dgles1=disabled -Dgles2=disabled \
    -Degl=disabled -Dglx=disabled -Dbuild-tests=false -Dzstd=disabled -Dmin-windows-version=10 \
    "-Dc_args=-ffile-prefix-map=$work=." "-Dcpp_args=-ffile-prefix-map=$work=." -Dc_link_args=-static -Dcpp_link_args=-static
  run nice ninja -C "$work/$arch" src/gallium/targets/wgl/libgallium_wgl.dll
  "$cpu-w64-mingw32-strip" -o "$work/out/okno_gl_$arch.dll" "$work/$arch/src/gallium/targets/wgl/libgallium_wgl.dll"
done
# 32-битные программы: OpenGL лежит в одном файле, а Vulkan собираем сами.
echo "Собираю Vulkan (x86)…"
run meson setup "$work/venus-x86" "$work/venus" --cross-file "$work/x86.ini" --buildtype=release --default-library=static \
  -Dllvm=disabled -Dgallium-drivers= -Dvulkan-drivers=virtio -Dplatforms=windows -Dopengl=false -Dgles1=disabled -Dgles2=disabled \
  -Degl=disabled -Dglx=disabled -Dbuild-tests=false -Dzstd=disabled -Dvideo-codecs= -Dmin-windows-version=10 \
  "-Dc_args=['-I$work/ddi','-ffile-prefix-map=$work=.']" "-Dcpp_args=-ffile-prefix-map=$work=." -Dc_link_args=-static -Dcpp_link_args=-static
run nice ninja -C "$work/venus-x86" src/virtio/vulkan/vulkan_virtio.dll
i686-w64-mingw32-strip -o "$work/out/vulkan_virtio_x86.dll" "$work/venus-x86/src/virtio/vulkan/vulkan_virtio.dll"
run i686-w64-mingw32-clang -O2 -Wall -Werror -shared -s -static -Wl,--kill-at Engine/graphics/vulkan_okno.c -o "$work/out/vulkan_okno_x86.dll"
# Один файл на программы ARM64 и x64 (ARM64X).
for name in vulkan_okno okno_gl; do
  for cpu in aarch64 arm64ec; do run $cpu-w64-mingw32-clang -O2 -Wall -Werror -c "$root/Engine/graphics/$name.c" -o "$work/$cpu.o"; done
  run arm64ec-w64-mingw32-clang -shared -marm64x -s -o "$work/out/$name.dll" "$work/aarch64.o" "$work/arm64ec.o"
done
rm -rf "$cache"/graphics-*
mkdir -p "$ready"
cp "$work"/out/*.dll "$ready/"
touch "$ready/done"
rm -rf "$out"; mkdir -p "$out"; cp "$ready"/*.dll "$out/"
