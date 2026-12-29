# Что проверено / What has been tested

Здесь только то, что действительно запускали в Okno. Если чего-то нет в таблице, это значит «не проверяли», а не «не работает».
Only things that were actually run in Okno. Anything missing here is untested, not necessarily broken.

Mac: Mac mini M4, 16 GB, macOS 27.

| Система / System | Итог / Result |
| --- | --- |
| Windows 11 для ARM64, русская / Russian (26100, 26300) | Установка, 3D через Metal, Coherence, папки, буфер обмена / Installation, 3D through Metal, Coherence, folders, clipboard |
| Windows 11 из Parallels (импорт диска / imported disk) | Работает / Works |
| Ubuntu 26.04 | Установка, 3D, папки, буфер обмена (текст и картинки), пауза / Installation, 3D, folders, clipboard (text and images), pause |
| Debian | То же, а также сеть и снимки диска / The same, plus networking and disk snapshots |
| Android | Не проверяли, официального образа ARM64 для виртуальных машин нет / Untested, there is no official ARM64 VM image |

| Программа в Windows / Windows app | Итог / Result |
| --- | --- |
| 1С:Предприятие | Работает, в том числе отдельным окном в Coherence / Works, including as a separate window in Coherence |
| iiko | Работает, выгрузка в Excel открывается на Mac / Works, Excel exports open on the Mac |
| Проводник Windows / File Explorer | Работает, но с 3D у нового окна могут пропасть надписи: откройте его заново или выключите 3D / Works, but with 3D a new window may lose some labels: open it again or turn 3D off |

Проверили другую программу? Напишите в Issues: название, версия, что работает и что нет. К сообщению о неполадке приложите отчёт: меню «Справка» → «Собрать отчёт о работе…». В нём нет имён, папок и документов, но перед отправкой его можно посмотреть.
Tested something else? Open an issue with its name, version and what works or doesn't. For problems, attach a report from Help → Create Diagnostic Report… It contains no names, folders or documents, and you can read it before sending.
