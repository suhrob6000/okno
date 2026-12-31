#!/bin/sh
# Собирает KosmicKrisp (Vulkan поверх Metal) из тех же исходников, что и UTM, с заплаткой Okno: каркасный режим.
# Нужны Xcode Command Line Tools и brew install meson ninja llvm libclc spirv-tools spirv-llvm-translator. Занимает около 5 минут.
# build-kosmickrisp.sh <куда положить файл>
set -eu
cd "$(dirname "$0")"
root=$PWD out=$1
case "$out" in /*) ;; *) out=$PWD/$out;; esac
brew=$(brew --prefix)
for tool in "$brew/bin/meson" "$brew/bin/ninja" "$brew/opt/llvm/bin/llvm-config" "$brew/opt/libclc" "$brew/opt/spirv-tools" "$brew/opt/spirv-llvm-translator"; do
  [ -e "$tool" ] || { echo "Нет $tool: brew install meson ninja llvm libclc spirv-tools spirv-llvm-translator" >&2; exit 1; }
done
cache=${OKNO_CACHE:-$PWD/.cache}
stamp=$(cat build-kosmickrisp.sh Engine/kosmickrisp/* | shasum -a 256 | cut -c1-16)
ready="$cache/kosmickrisp-$stamp.dylib"
if [ -f "$ready" ]; then cp "$ready" "$out"; exit; fi
mkdir -p "$cache"
work=$(mktemp -d /private/tmp/okno-kosmickrisp.XXXXXX)
trap 'rm -rf "$work"' EXIT
fetch() {   # папка, файл, сумма, адрес
  ok() { [ -f "$cache/$2" ] && [ "$(shasum -a 256 < "$cache/$2" | cut -c1-64)" = "$3" ]; }
  for try in 1 2 3; do
    ok "$@" && break
    echo "Скачиваю $2…"
    curl -fL --no-progress-meter --connect-timeout 15 --speed-limit 1000 --speed-time 40 -o "$cache/$2" "$4" || true
  done
  ok "$@" || { echo "Не удалось скачать $2: контрольная сумма не совпала" >&2; exit 1; }
  mkdir "$work/$1"
  tar xf "$cache/$2" -C "$work/$1" --strip-components 1
}
pypi=https://files.pythonhosted.org/packages/source commit=eed3e1d9bff9eb38890e0f241e87846cdd729fdf
fetch mesa mesa-host-$commit.tar.gz 6d528c39659e18e41efd1698d1f7c2fb9406bab297af8b0c572f610c2c867ab8 https://gitlab.freedesktop.org/osy/mesa/-/archive/$commit/mesa-$commit.tar.gz
fetch bison bison-3.8.2.tar.xz 9bba0214ccf7f1079c5d59210045227bcf619519840ebfa80cd3849cff5a5bf2 https://mirrors.kernel.org/gnu/bison/bison-3.8.2.tar.xz
fetch mako mako-1.4.3.tar.gz cd6537fe88d5fec315c55c2f8529bc4ce7a9a352ad7db3eeaa6a66e2dd4ec37a $pypi/m/mako/mako-1.4.3.tar.gz
fetch markupsafe markupsafe-3.0.4.tar.gz 2e9ad7dd851bf45fab9f75cbff4cb493fee9979e8d8c7c9c3ee119022518edd6 $pypi/m/markupsafe/markupsafe-3.0.4.tar.gz
fetch packaging packaging-26.4.tar.gz c4b671c41ddb9bf26e543c37723610d28fb6bf7affc4da17cf048d419d2c062a $pypi/p/packaging/packaging-26.4.tar.gz
fetch pyyaml pyyaml-6.0.5.tar.gz 0a4ff1cc504d5eb9d6b29df2b701379809d9a98a6d30c09a0ae135feb9b3b5f4 $pypi/p/pyyaml/pyyaml-6.0.5.tar.gz
patch -s -p1 -d "$work/mesa" < Engine/kosmickrisp/wireframe.patch
run() { "$@" > "$work/log" 2>&1 || { grep -E 'error|ERROR' "$work/log" | tail -20 >&2; tail -20 "$work/log" >&2; echo "Не собралось: $*" >&2; exit 1; }; }
mkdir "$work/python"
for module in "$work"/mako/mako "$work"/markupsafe/src/markupsafe "$work"/packaging/src/packaging "$work"/pyyaml/lib/yaml; do cp -R "$module" "$work/python/"; done
echo "Собираю bison…"
(cd "$work/bison" && run ./configure --prefix="$work/bison-ready" --disable-nls && run make -j4 && run make install)
export PYTHONPATH="$work/python" PYTHONDONTWRITEBYTECODE=1 CC=/usr/bin/clang CXX=/usr/bin/clang++ OBJC=/usr/bin/clang
export PATH="$work/bison-ready/bin:$brew/opt/llvm/bin:$brew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PKG_CONFIG_PATH="$brew/opt/libclc/share/pkgconfig:$brew/lib/pkgconfig:$brew/share/pkgconfig"
echo "Собираю KosmicKrisp…"
min=-mmacosx-version-min=26.0 map=-ffile-prefix-map=$work=.
run meson setup "$work/out" "$work/mesa" --prefix=/usr --sysconfdir=/etc --buildtype=release -Db_ndebug=true -Dvulkan-drivers=kosmickrisp -Dgallium-drivers= -Dplatforms=macos \
  -Dopengl=false -Dgles1=disabled -Dgles2=disabled -Degl=disabled -Dglx=disabled -Dgbm=disabled -Dllvm=enabled -Dzstd=disabled -Dbuild-tests=false -Dvideo-codecs= \
  "-Dc_args=$min $map" "-Dcpp_args=$min $map" "-Dobjc_args=$min $map" "-Dc_link_args=$min -Wl,-dead_strip_dylibs" "-Dcpp_link_args=$min -Wl,-dead_strip_dylibs"
file=src/kosmickrisp/vulkan/libvulkan_kosmickrisp.dylib
run nice ninja -C "$work/out" $file
# Готовый драйвер должен обходиться тем, что есть в macOS: Homebrew нужен только для сборки.
if otool -L "$work/out/$file" | grep -q "$brew"; then echo "Драйвер зависит от Homebrew" >&2; exit 1; fi
strip -x "$work/out/$file"
rm -f "$cache"/kosmickrisp-*.dylib
cp "$work/out/$file" "$ready"
cp "$ready" "$out"
