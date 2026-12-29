# Okno

Windows 11 на Mac с процессором Apple: в окне, на весь экран или вперемешку с программами macOS.
Бесплатно и с открытым кодом.

*Okno runs Windows 11 ARM on Apple Silicon Macs, with Metal-accelerated 3D and a coherence mode. The interface is in Russian for now. [English summary](#in-english)*

## Что умеет

- **Coherence.** Каждая программа Windows становится отдельным окном Mac, а «Пуск» появляется в Dock.
- **3D через Metal.** Рабочий стол и программы с Direct3D 11 рисует видеокарта Mac.
- **Установка Windows.** Okno сам обходит проверку TPM, ставит драйверы и свой агент.
- **Импорт** готовых машин из Parallels, VMware, VirtualBox и Hyper-V. Исходный диск только читается.
- **Общие папки**, общий буфер обмена, печать на принтер Mac, документы Windows открываются на Mac.
- **Снимки**, копии машин, автопауза, проброс портов, Windows как отдельный компьютер в вашей сети.
- **Инструменты** для Mac: снимки экрана и другие мелочи в духе Toolbox.

## Что понадобится

- Mac с процессором Apple (M1 или новее) и macOS 14 или новее. Проверено пока только на macOS 27, Mac mini M4.
- 8 ГБ памяти, лучше 16, и около 40 ГБ на диске.
- Образ Windows 11 ARM64 с [сайта Microsoft](https://www.microsoft.com/software-download/windows11arm64) и ваша лицензия Windows.
- Драйверы [virtio-win](https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/stable-virtio/virtio-win.iso).

## Установка

1. Скачайте DMG со страницы [выпусков](../../releases) и перетащите Okno в «Программы».
2. Откройте Okno. macOS скажет, что не может проверить программу: нажмите «Готово».
3. Откройте «Системные настройки» → «Конфиденциальность и безопасность» и внизу нажмите «Всё равно открыть».
   У проекта нет платной подписи Apple, поэтому так нужно сделать один раз для каждой версии.
4. Нажмите «Установить Windows», выберите оба образа и нажмите «Создать».
5. Пройдите мастер Windows. После первого входа Okno поставит драйверы и один раз перезапустит Windows.

По умолчанию Windows создаст местную учётную запись без пароля. Аккаунт Microsoft можно добавить потом в её «Параметрах».

Общим папкам нужна Samba. Установите [Homebrew](https://brew.sh), затем выполните в Терминале:

```sh
brew install samba
```

## Что стоит знать

- Программа молодая. Делайте копии важных данных.
- Известная ошибка: в Проводнике Windows с 3D иногда пропадает часть надписей. Помогает закрыть и снова открыть окно. Это сбой драйвера 3D.
- Драйвер 3D экспериментальный. Если картинка ломается, выключите «Ускорение 3D через Metal» в настройках машины.
- Программы для обычных компьютеров (x64) работают через встроенный в Windows эмулятор. Игры с античитом и программы со своими драйверами x64 не запустятся.
- В Coherence закрытая часть нижнего окна показывает картинку верхнего. Это бывает заметно в Mission Control.
- Без сертификата разработчика macOS после обновления Okno может снова спросить о доступе к папкам.

## Сборка из исходников

Нужен Xcode. Движок скрипт скачает сам из официальных выпусков [UTM](https://github.com/utmapp/UTM) и [viogpu-wddm](https://github.com/utmapp/viogpu-wddm) и сверит контрольные суммы.

```sh
sh build.sh        # Okno.app рядом со скриптом
sh make-dmg.sh     # установщик в dist/
OKNO_ENGINE3D="$PWD/Engine/3d" swift test
```

`Sources/Okno` — приложение, `Sources/OknoCore` — запуск QEMU, протоколы и агент для Windows (`Guest`), `Engine` — запускающая программа и сетевой помощник.

## Лицензия

Код Okno — [MIT](LICENSE). В сборку входят QEMU и другие программы со своими лицензиями: [THIRD-PARTY.md](THIRD-PARTY.md).
Okno не связан с Microsoft, Parallels и UTM. Спасибо команде UTM: без их работы над 3D этой программы не было бы.

## In English

Okno is a free Windows 11 ARM virtual machine app for Apple Silicon (macOS 14+, tested on macOS 27 only).
Download the DMG from [Releases](../../releases), drag Okno to Applications, open it once, then allow it in
System Settings → Privacy & Security → Open Anyway (the app is not notarized). You need a Windows 11 ARM64 ISO from Microsoft,
the virtio-win ISO and your own Windows licence. Shared folders need `brew install samba`.
