# Сторонние компоненты / Third-party components

Исходники самого Okno распространяются по лицензии MIT ([LICENSE](LICENSE)). В готовую сборку (DMG) также входят
отдельные программы и библиотеки со своими лицензиями. Их файлы не изменены: `get-engine.sh` берёт их из официальных
выпусков, оставляет код для Apple Silicon и подписывает заново. У `render-server` дополнительно изменён путь поиска библиотек.

The Okno source code is MIT licensed. Release builds also contain the unmodified components below, taken by
`get-engine.sh` from the official releases, thinned to arm64 and re-signed.

| Компонент | Лицензия | Исходный код |
| --- | --- | --- |
| QEMU 10.0.12, UTM Edition (`qemu-aarch64-softmmu`, `qemu-img`) | GPL-2.0 | <https://github.com/utmapp/qemu/releases/tag/v10.0.12-utm> |
| UTM 5.0.9 (сборка библиотек, `render-server`) | Apache-2.0 | <https://github.com/utmapp/UTM/tree/v5.0.9> |
| EDK II (`edk2-*.fd`), SeaBIOS (`vgabios-ramfb.bin`) | BSD-2-Clause-Patent и другие; LGPL-3.0 | в составе исходников QEMU |
| Драйвер Windows viogpu-wddm 0.6 | BSD-3-Clause; Mesa — MIT | <https://github.com/utmapp/viogpu-wddm/tree/v0.6> |
| DXMT | LGPL-2.1-or-later | <https://github.com/utmapp/dxmt> |
| virglrenderer | MIT | <https://github.com/utmapp/virglrenderer> |
| ANGLE (`EGL`, `GLESv2`) | BSD-3-Clause | <https://github.com/utmapp/WebKit> |
| libepoxy | MIT | <https://github.com/utmapp/libepoxy> |
| Vulkan Loader | Apache-2.0 | <https://github.com/KhronosGroup/Vulkan-Loader> |
| SPICE server | LGPL-2.1-or-later | <https://gitlab.freedesktop.org/spice/spice> |
| GLib, GStreamer | LGPL-2.1-or-later | <https://gitlab.gnome.org/GNOME/glib>, <https://gitlab.freedesktop.org/gstreamer/gstreamer> |
| libusb, usbredir | LGPL-2.1-or-later | <https://github.com/libusb/libusb>, <https://gitlab.freedesktop.org/spice/usbredir> |
| gettext (`intl`), libiconv | LGPL-2.1-or-later | <https://ftp.gnu.org/gnu/gettext/>, <https://ftp.gnu.org/gnu/libiconv/> |
| OpenSSL 1.1.1 | OpenSSL и SSLeay | <https://github.com/openssl/openssl/tree/OpenSSL_1_1_1-stable> |
| libslirp | BSD-3-Clause | <https://github.com/utmapp/libslirp> |
| pixman, libffi | MIT | <https://gitlab.freedesktop.org/pixman/pixman>, <https://github.com/libffi/libffi> |
| libjpeg-turbo, Opus, Zstandard | BSD / IJG | <https://github.com/libjpeg-turbo/libjpeg-turbo>, <https://github.com/xiph/opus>, <https://github.com/facebook/zstd> |

Точные версии библиотек и заплатки к ним: <https://github.com/utmapp/UTM/tree/v5.0.9/patches>.
Тексты лицензий лежат в папке [`licenses`](licenses) и внутри приложения: `Contents/Resources/Engine/3d/licenses`.
Архив исходников QEMU приложен к каждому выпуску Okno рядом с DMG.

Windows, драйверы virtio-win и Samba в состав Okno не входят. Windows и Microsoft — товарные знаки Microsoft,
Parallels — товарный знак Parallels International GmbH. Okno с этими компаниями не связано.
