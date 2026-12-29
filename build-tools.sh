#!/bin/sh
# Собирает из официальных исходников smbd и pdbedit (общие папки) и wimlib-imagex (образ Windows) в Engine/tools.
# Нужны только Xcode Command Line Tools. Контрольные суммы проверяются. Занимает 10–20 минут.
set -eu
cd "$(dirname "$0")"
root=$PWD
cache=${OKNO_CACHE:-$PWD/.cache}
mkdir -p "$cache"
fetch() {   # файл, сумма, адреса
  file=$1 sum=$2; shift 2
  ok() { [ -f "$cache/$file" ] && [ "$(shasum -a 256 < "$cache/$file" | cut -c1-64)" = "$sum" ]; }
  ok && return
  for try in 1 2 3; do for url in "$@"; do
    echo "Скачиваю $file…"
    curl -fL --no-progress-meter -C - --connect-timeout 15 --speed-limit 1000 --speed-time 40 -o "$cache/$file" "$url" || true
    ok && return
    # Целый, но не тот файл продолжать нельзя.
    [ "$try" = 2 ] && rm -f "$cache/$file"
  done; done
  echo "Не удалось скачать $file: контрольная сумма не совпала" >&2; exit 1
}
fetch gmp-6.3.0.tar.xz a3c2b80201b89e68616f4ad30bc66aee4927c3ce50e33929ca819d5c43538898 https://mirrors.kernel.org/gnu/gmp/gmp-6.3.0.tar.xz https://ftpmirror.gnu.org/gmp/gmp-6.3.0.tar.xz
fetch nettle-4.0.tar.gz 3addbc00da01846b232fb3bc453538ea5468da43033f21bb345cb1e9073f5094 https://mirrors.kernel.org/gnu/nettle/nettle-4.0.tar.gz https://ftpmirror.gnu.org/nettle/nettle-4.0.tar.gz
fetch bison-3.8.2.tar.xz 9bba0214ccf7f1079c5d59210045227bcf619519840ebfa80cd3849cff5a5bf2 https://mirrors.kernel.org/gnu/bison/bison-3.8.2.tar.xz https://ftpmirror.gnu.org/bison/bison-3.8.2.tar.xz
fetch libtasn1-4.21.0.tar.gz 1d8a444a223cc5464240777346e125de51d8e6abf0b8bac742ac84609167dc87 https://mirrors.kernel.org/gnu/libtasn1/libtasn1-4.21.0.tar.gz https://ftpmirror.gnu.org/libtasn1/libtasn1-4.21.0.tar.gz
fetch gnutls-3.8.14.tar.xz 7e2d258071f5db9620aa7ff34259331d004f7beafa3eb18560cfaf60acfbf02a https://mirrors.dotsrc.org/gcrypt/gnutls/v3.8/gnutls-3.8.14.tar.xz https://www.gnupg.org/ftp/gcrypt/gnutls/v3.8/gnutls-3.8.14.tar.xz
fetch samba-4.25.4.tar.gz 1a9e4545100e412e5404879689e07be8d9ded2b9675745984dbe115ec3e61355 https://www.mirrorservice.org/sites/ftp.samba.org/stable/samba-4.25.4.tar.gz https://download.samba.org/pub/samba/stable/samba-4.25.4.tar.gz
fetch wimlib-1.14.5.tar.gz 84221a3abd5b91228f15f8e6065c335a336237b5738197b75bf419eea561a194 https://deb.debian.org/debian/pool/main/w/wimlib/wimlib_1.14.5.orig.tar.gz https://wimlib.net/downloads/wimlib-1.14.5.tar.gz

# Сборка идёт в папке без пробелов и не видит библиотек Homebrew.
work=${OKNO_WORK:-$(mktemp -d /private/tmp/okno-tools.XXXXXX)}
[ -n "${OKNO_WORK:-}" ] || trap 'rm -rf "$work"' EXIT
pre=$work/prefix
mkdir -p "$pre/bin" "$work/shim"
export MACOSX_DEPLOYMENT_TARGET=14.0 LC_ALL=C PATH="$work/shim:$pre/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export CC=clang CFLAGS="-O2 -arch arm64 -mmacosx-version-min=14.0 -ffile-prefix-map=$work=." 
export CPPFLAGS="-I$pre/include" LDFLAGS="-L$pre/lib -mmacosx-version-min=14.0"
# Вместо pkg-config: сборке нужны только наши библиотеки и zlib из macOS.
cat > "$work/shim/pkg-config" <<P
#!/bin/sh
case "\$*" in *--version*) echo 0.29; exit;; *--atleast-pkgconfig-version*) exit;; esac
case "\$*" in *gnutls*) l="-lgnutls -ltasn1 -lhogweed -lnettle -lgmp -framework Security -framework CoreFoundation" v=3.8.14;; *zlib*) l="-lz" v=1.2.12;; *tasn1*) l="-ltasn1" v=4.21.0;; *hogweed*) l="-lhogweed -lnettle -lgmp" v=4.0;; *nettle*) l="-lnettle" v=4.0;; *) exit 1;; esac
case "\$*" in *--modversion*) echo \$v; exit;; *--variable*) echo; exit;; esac
out=
case "\$*" in *--cflags*) out="-I$pre/include";; esac
case "\$*" in *--libs*) out="\$out -L$pre/lib \$l";; esac
echo \$out
P
chmod +x "$work/shim/pkg-config"
export PKG_CONFIG="$work/shim/pkg-config"
jobs=${OKNO_JOBS:-4}
step() {   # имя, архив, команды
  [ -f "$work/$1.done" ] && return
  echo "Собираю $1…"
  rm -rf "$work/$1"; mkdir "$work/$1"
  tar xf "$cache/$2" -C "$work/$1" --strip-components 1
  (cd "$work/$1" && "build_$1") > "$work/$1.log" 2>&1 || { tail -40 "$work/$1.log" >&2; echo "Не собралось: $1" >&2; exit 1; }
  touch "$work/$1.done"
}
build_gmp() { ./configure --prefix="$pre" --disable-shared --enable-static --with-pic && make -j$jobs && make install; }
build_bison() { ./configure --prefix="$pre" --disable-nls && make -j$jobs && make install; }   # нужен только для сборки Samba
build_nettle() { ./configure --prefix="$pre" --libdir="$pre/lib" --disable-shared --enable-static --disable-documentation --disable-openssl && make -j$jobs && make install; }
build_libtasn1() { ./configure --prefix="$pre" --disable-shared --enable-static --disable-doc && make -j$jobs && make install; }
build_gnutls() {
  ./configure --prefix="$pre" --sysconfdir=/etc --disable-shared --enable-static --disable-doc --disable-tools --disable-tests --disable-cxx --disable-nls \
    --with-included-unistring --without-p11-kit --without-idn --without-zlib --without-brotli --without-zstd \
    --without-tpm --without-tpm2 --disable-libdane --disable-guile --with-default-trust-store-file=/etc/ssl/cert.pem && make -j$jobs && make install
}
build_wimlib() { ./configure --disable-shared --enable-static --without-fuse --without-ntfs-3g && make -j$jobs wimlib-imagex; }
build_samba() {
  export PYTHONHASHSEED=1
  # Все каталоги smbd получает из smb.conf, здесь только ничего не значащие значения.
  ./configure --bundled-libraries=ALL --private-libraries=ALL --nonshared-binary=smbd/smbd,pdbedit \
    --disable-python --without-ad-dc --without-ads --without-ldap --without-ldb-lmdb --without-winbind --without-pam --without-acl-support \
    --without-libarchive --without-json --without-regedit --without-syslog --without-utmp --without-automount --without-quotas --without-gettext \
    --without-gpgme --disable-cups --disable-iprint --disable-cephfs --disable-glusterfs --disable-avahi --disable-spotlight --disable-wsp --without-smb1-server --without-systemd \
    --with-static-modules=pdb_tdbsam,vfs_default,vfs_widelinks --with-shared-modules='!DEFAULT,!FORCED' \
    --prefix=/usr/local/okno --sysconfdir=/etc/okno --localstatedir=/var/okno &&
  # Генераторы кода Heimdal Samba ищет в bin/, туда их кладёт только build.
  python3 buildtools/bin/waf build -j$jobs --targets=compile_et,asn1_compile &&
  # install, а не build: нужны варианты .inst, в них нет путей папки сборки.
  python3 buildtools/bin/waf install -j$jobs --targets=smbd/smbd,pdbedit --destdir="$work/inst"
}
step gmp gmp-6.3.0.tar.xz
step nettle nettle-4.0.tar.gz
step libtasn1 libtasn1-4.21.0.tar.gz
step gnutls gnutls-3.8.14.tar.xz
step wimlib wimlib-1.14.5.tar.gz
step bison bison-3.8.2.tar.xz
step samba samba-4.25.4.tar.gz

out=$root/Engine/tools.new
rm -rf "$out"; mkdir -p "$out/bin"
cp "$work/wimlib/wimlib-imagex" "$out/bin/"
cp "$work/samba/bin/default/source3/smbd/smbd.inst" "$out/bin/smbd"
cp "$work/samba/bin/default/source3/utils/pdbedit.inst" "$out/bin/pdbedit"
for file in "$out"/bin/*; do
  chmod 755 "$file"; strip -Sx "$file" 2>/dev/null
  # Годятся только системные библиотеки: остальные есть лишь на этом компьютере.
  if otool -L "$file" | tail -n +2 | grep -vE '^[[:space:]]*(/usr/lib/|/System/)'; then echo "Лишняя библиотека в $file" >&2; exit 1; fi
  otool -l "$file" | awk '/LC_RPATH/{f=1} f&&$1=="path"{print $2;f=0}' | sort -u | while read -r r; do install_name_tool -delete_rpath "$r" "$file"; done
  if strings - "$file" | grep -E "$work|/opt/homebrew|/Users/"; then echo "Путь этого компьютера в $file" >&2; exit 1; fi
  codesign --force -s - "$file" 2>/dev/null
done
rm -rf Engine/tools
mv "$out" Engine/tools
echo "Инструменты готовы: $root/Engine/tools"
