# Сторонние компоненты / Third-party components

Исходники самого Okno распространяются по лицензии MIT ([LICENSE](LICENSE)). В готовую сборку (DMG) также входят
отдельные программы и библиотеки со своими лицензиями. Samba и wimlib `build-tools.sh` собирает из неизменённых официальных
исходников. Файлы остальных не изменены: `get-engine.sh` берёт их из официальных
выпусков, оставляет код для Apple Silicon и подписывает заново. `render-server` собирает `build-render-server.sh` из исходников
virglrenderer с заплатками из [`Engine/render-server`](Engine/render-server). OpenGL для Windows собирает `build-graphics.sh`
из исходников Mesa с заплатками из [`Engine/graphics`](Engine/graphics), там же собирается Vulkan для 32-битных программ.
KosmicKrisp собирает `build-kosmickrisp.sh` с заплаткой из [`Engine/kosmickrisp`](Engine/kosmickrisp).

The Okno source code is MIT licensed. Release builds also contain the components below, taken unmodified by
`get-engine.sh` from the official releases, thinned to arm64 and re-signed.
Samba and wimlib are built by `build-tools.sh` from unmodified official sources. `render-server` is built by
`build-render-server.sh` from virglrenderer with the patches in `Engine/render-server`, and OpenGL for Windows by
`build-graphics.sh` from Mesa with the patches in `Engine/graphics`, together with Vulkan for 32-bit apps. KosmicKrisp is built by
`build-kosmickrisp.sh` with the patch in `Engine/kosmickrisp`.

| Компонент | Лицензия | Исходный код |
| --- | --- | --- |
| QEMU 10.0.12, UTM Edition (`qemu-aarch64-softmmu`, `qemu-img`) | GPL-2.0 | <https://github.com/utmapp/qemu/releases/tag/v10.0.12-utm> |
| UTM 5.0.9 (сборка библиотек) | Apache-2.0 | <https://github.com/utmapp/UTM/tree/v5.0.9> |
| EDK II (`edk2-*.fd`), SeaBIOS (`vgabios-ramfb.bin`) | BSD-2-Clause-Patent и другие; LGPL-3.0 | в составе исходников QEMU |
| Драйвер Windows viogpu-wddm 0.6 | BSD-3-Clause; Mesa — MIT | <https://github.com/utmapp/viogpu-wddm/tree/v0.6> |
| Драйверы Windows virtio-win 0.1.302 (NetKVM, viogpudo, Balloon, vioserial), без изменений | BSD-3-Clause ([текст](licenses/virtio-win.txt)) | <https://github.com/virtio-win/kvm-guest-drivers-windows> |
| DXMT | LGPL-2.1-or-later | <https://github.com/utmapp/dxmt> |
| virglrenderer (`virglrenderer.1` — без изменений, `render-server` — с заплатками) | MIT | <https://github.com/utmapp/virglrenderer/tree/dd0652b13e589c4c124ea79123a3adcd85173f4f> |
| directx-native (описания Direct3D, внутри `render-server`) | Apache-2.0 | <https://github.com/osy/directx-native/tree/942bd55dc51c06ec6b905bbf64ebab8e913aed43> |
| ANGLE (`EGL`, `GLESv2`) | BSD-3-Clause | <https://github.com/utmapp/WebKit> |
| libepoxy | MIT | <https://github.com/utmapp/libepoxy> |
| KosmicKrisp (`vulkan_kosmickrisp`), Mesa 26.3.0-devel, с заплаткой | MIT ([текст](licenses/mesa.txt)) | <https://gitlab.freedesktop.org/osy/mesa/-/tree/eed3e1d9bff9eb38890e0f241e87846cdd729fdf> |
| Mesa Venus (`vulkan_virtio_x86.dll`), без изменений | MIT ([текст](licenses/mesa.txt)) | <https://github.com/utmapp/mesa/tree/3eac9d327e> |
| libdxg (заголовки WDDM внутри `vulkan_virtio_x86.dll`) | MIT ([текст](licenses/libdxg.txt)) | <https://github.com/microsoft/libdxg/tree/5c28ebb4ead460c23ec5e87decb7d1af7285bb59> |
| DirectX-Headers 1.618.1 (заголовки внутри `vulkan_virtio_x86.dll`) | MIT ([текст](licenses/directx-headers.txt)) | <https://github.com/microsoft/DirectX-Headers/tree/v1.618.1> |
| Mesa 26.3.3 (`okno_gl_x64.dll`, `okno_gl_arm64.dll`, `okno_gl_x86.dll`), с заплатками | MIT и другие ([текст](licenses/mesa.txt)) | <https://archive.mesa3d.org/mesa-26.3.3.tar.xz> |
| zlib 1.3.1 (внутри `okno_gl_*.dll`) | zlib ([текст](licenses/zlib.txt)) | <https://zlib.net/> |
| llvm-mingw 20261215 (библиотеки C и C++ внутри `okno_gl*.dll`, `vulkan_okno*.dll` и `vulkan_virtio_x86.dll`) | Apache-2.0 с исключением LLVM; mingw-w64 — ZPL-2.1 и другие ([текст](licenses/llvm-mingw.txt)) | <https://github.com/mstorsjo/llvm-mingw> |
| Vulkan Loader | Apache-2.0 | <https://github.com/KhronosGroup/Vulkan-Loader> |
| SPICE server | LGPL-2.1-or-later | <https://gitlab.freedesktop.org/spice/spice> |
| GLib, GStreamer | LGPL-2.1-or-later | <https://gitlab.gnome.org/GNOME/glib>, <https://gitlab.freedesktop.org/gstreamer/gstreamer> |
| libusb, usbredir | LGPL-2.1-or-later | <https://github.com/libusb/libusb>, <https://gitlab.freedesktop.org/spice/usbredir> |
| gettext (`intl`), libiconv | LGPL-2.1-or-later | <https://ftp.gnu.org/gnu/gettext/>, <https://ftp.gnu.org/gnu/libiconv/> |
| OpenSSL 1.1.1 | OpenSSL и SSLeay | <https://github.com/openssl/openssl/tree/OpenSSL_1_1_1-stable> |
| libslirp | BSD-3-Clause | <https://github.com/utmapp/libslirp> |
| pixman, libffi | MIT | <https://gitlab.freedesktop.org/pixman/pixman>, <https://github.com/libffi/libffi> |
| libjpeg-turbo, Opus, Zstandard | BSD / IJG | <https://github.com/libjpeg-turbo/libjpeg-turbo>, <https://github.com/xiph/opus>, <https://github.com/facebook/zstd> |
| Samba 4.25.4 (`smbd`, `pdbedit`; внутри talloc, tdb, tevent, ldb) | GPL-3.0-or-later; библиотеки — LGPL-3.0-or-later | <https://download.samba.org/pub/samba/stable/samba-4.25.4.tar.gz> |
| Heimdal, popt (в составе Samba) | BSD-3-Clause; MIT | в составе исходников Samba |
| GnuTLS 3.8.14 (внутри libunistring), libtasn1 4.21.0 | LGPL-2.1-or-later; libunistring — LGPL-3.0-or-later | <https://www.gnupg.org/ftp/gcrypt/gnutls/v3.8/gnutls-3.8.14.tar.xz>, <https://ftp.gnu.org/gnu/libtasn1/libtasn1-4.21.0.tar.gz> |
| Nettle 4.0, GMP 6.3.0 | LGPL-3.0-or-later | <https://ftp.gnu.org/gnu/nettle/nettle-4.0.tar.gz>, <https://ftp.gnu.org/gnu/gmp/gmp-6.3.0.tar.xz> |
| wimlib 1.14.5 (`wimlib-imagex`) | GPL-3.0-or-later | <https://wimlib.net/downloads/wimlib-1.14.5.tar.gz> |

Точные версии библиотек и заплатки к ним: <https://github.com/utmapp/UTM/tree/v5.0.9/patches>.
Тексты лицензий лежат в папке [`licenses`](licenses) и внутри приложения: `Contents/Resources/Engine/3d/licenses`.
Исходники QEMU, Samba, wimlib и их библиотек приложены к каждому выпуску Okno рядом с DMG.

Windows в состав Okno не входит. Windows и Microsoft — товарные знаки Microsoft,
Parallels — товарный знак Parallels International GmbH. Okno с этими компаниями не связано.
