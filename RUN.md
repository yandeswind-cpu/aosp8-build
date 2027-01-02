# Как запустить наш образ Android 8.1 самому

Этот образ — наш собственный Android 8.1 для ARM64 (aarch64), собранный из наших частей.
Это не прошивка для телефона. Образ запускается в QEMU на компьютере или в Termux на телефоне.

## Что скачать

Все файлы лежат в релизе [aosp8-parts](https://github.com/yandeswind-cpu/aosp8-build/releases/tag/aosp8-parts):

- `boot.img` — ядро и начальный образ (ramdisk) в одном файле.
- `recovery.img` — то же самое, что `boot.img`. Это запасная копия.
- `system.img.gz` — наш system-образ Android 8.1 (внутри 2,5 ГБ, распакуется в `system.img`).
- `vendor.img.gz` — vendor-часть с программной графикой (распакуется в `vendor.img`).
- `userdata.img.gz` — чистые данные пользователя (распакуется в `userdata.img`).
- `cache.img.gz` — раздел cache (распакуется в `cache.img`).

Важно:

- `boot.img` и `recovery.img` нельзя подключить как диск. Это загрузочные файлы Android.
  Для QEMU нужно достать из них `kernel-ranchu` и `ramdisk.cpio`. Поможет скрипт `tools/unpack_boot.py`.
- Нужно примерно 4 ГБ свободного места на диске (после распаковки).

---

## Windows (QEMU)

### 1. Что установить

1. **QEMU для Windows** — скачайте установщик с https://www.qemu.org/download/#windows
   (например, с qemu.weilnetz.de). При установке оставьте путь по умолчанию.
2. **7-Zip** — https://www.7-zip.org/ (нужен, чтобы распаковать `.gz`).
3. **Python 3** — https://www.python.org/downloads/ (при установке отметьте галочку
   **Add Python to PATH**).
4. **ADB (platform-tools)** — https://developer.android.com/tools/releases/platform-tools
   Скачайте ZIP и распакуйте, например, в `C:\platform-tools`.

Проверьте в командной строке (Win+R → `cmd` → Enter):

```bat
qemu-system-aarch64 --version
python --version
```

Если команда не найдена, перезапустите командную строку. Если Python не находится, используйте
`py -3` вместо `python`.

### 2. Скачайте файлы образа

Создайте папку `C:\android81` и скачайте туда из релиза `aosp8-parts`:

- `boot.img`
- `recovery.img`
- `system.img.gz`
- `vendor.img.gz`
- `userdata.img.gz`
- `cache.img.gz`

Также скачайте в эту папку скрипт
[`tools/unpack_boot.py`](tools/unpack_boot.py) (на GitHub: кнопка Raw → сохранить как `unpack_boot.py`).

### 3. Распакуйте файлы

В папке `C:\android81`:

1. Для каждого файла `*.gz` (кроме `system.img.gz` тоже) нажмите правой кнопкой →
   **7-Zip → Extract Here**. Получатся `system.img`, `vendor.img`, `userdata.img`, `cache.img`.
   Распаковка `system.img.gz` занимает время и около 2,5 ГБ.
2. Откройте командную строку в папке `C:\android81` (кликните по адресной строке Проводника,
   введите `cmd` и Enter).

Выполните:

```bat
python unpack_boot.py boot.img
```

Появятся два файла: `kernel-ranchu` и `ramdisk.cpio`.

`recovery.img` — такая же запасная копия. Если `boot.img` потерян или испорчен, сделайте то же
самое с ним:

```bat
python unpack_boot.py recovery.img
```

### 4. Запустите QEMU

В той же командной строке (одна строка, копируйте целиком):

```bat
qemu-system-aarch64 -M virt -cpu cortex-a57 -smp 2 -m 2048 -nographic -monitor none -serial stdio -netdev user,id=net0,hostfwd=tcp:127.0.0.1:5555-:5556 -device virtio-net-device,netdev=net0 -device virtio-rng-device -kernel kernel-ranchu -initrd ramdisk.cpio -append "console=ttyAMA0 androidboot.console=ttyAMA0 earlycon=pl011,0x09000000 androidboot.hardware=ranchu androidboot.selinux=permissive loglevel=7" -drive file=vendor.img,format=raw,if=none,id=vendor,readonly=on -device virtio-blk-device,drive=vendor -drive file=userdata.img,format=raw,if=none,id=data,cache=writethrough -device virtio-blk-device,drive=data -drive file=cache.img,format=raw,if=none,id=cache,cache=writethrough -device virtio-blk-device,drive=cache -drive file=system.img,format=raw,if=none,id=sys,readonly=on -device virtio-blk-device,drive=sys
```

В окне пойдут строки загрузки. Дождитесь строки:

```
init: processing action (sys.boot_completed=1)
```

Первый запуск медленный: от старта до этой строки проходит 1–2 минуты. Рабочий стол рисуется
программно, поэтому после `sys.boot_completed=1` подождите ещё примерно 2 минуты.

Картинка рабочего стола не выводится в окно QEMU. Смотреть её нужно через ADB (ниже).
Если хотите видеть и управлять экраном в отдельном окне, поставьте дополнительно
[scrcpy](https://github.com/Genymobile/scrcpy) и запустите `scrcpy -s 127.0.0.1:5555`
(после `adb connect`).

### 5. Подключитесь через ADB и сделайте скриншот

Откройте **второе** окно командной строки:

```bat
cd /d C:\platform-tools
adb connect 127.0.0.1:5555
adb -s 127.0.0.1:5555 exec-out screencap -p > screen.png
```

Откройте `C:\platform-tools\screen.png` — это экран Android.

Если `adb devices` показывает `offline`, повторите:

```bat
adb disconnect 127.0.0.1:5555
adb connect 127.0.0.1:5555
```

### 6. Как выключить и сбросить данные

- Выключить: нажмите `Ctrl+A`, потом `X` в окне QEMU (или просто закройте окно).
- Данные сохраняются в `userdata.img`. Чтобы начать с чистого листа, удалите `userdata.img`,
  заново распакуйте `userdata.img.gz` и запустите QEMU снова.

---

## Телефон (Termux + QEMU)

Нужен ARM64-телефон (почти все современные), Android 7+, 6 ГБ ОЗУ или больше и около 4 ГБ
свободного места. Лучше поставить Termux из F-Droid или с GitHub
(версия из Play Store устарела): https://termux.dev/

1. Откройте Termux и выполните:

```sh
termux-setup-storage
pkg update && pkg upgrade -y
pkg install -y qemu-system-aarch64-headless qemu-utils qemu-common python gzip curl android-tools
```

2. Скачайте файлы образа и скрипт:

```sh
mkdir -p ~/android81 && cd ~/android81
base=https://github.com/yandeswind-cpu/aosp8-build/releases/download/aosp8-parts
curl -L -O $base/boot.img
curl -L -O $base/recovery.img
curl -L -O $base/system.img.gz
curl -L -O $base/vendor.img.gz
curl -L -O $base/userdata.img.gz
curl -L -O $base/cache.img.gz
curl -L -O https://raw.githubusercontent.com/yandeswind-cpu/aosp8-build/main/tools/unpack_boot.py
```

3. Распакуйте:

```sh
for f in *.gz; do gzip -d "$f"; done
python unpack_boot.py boot.img
```

(Если `boot.img` испорчен, сделайте `python unpack_boot.py recovery.img`.)

4. Разрешите телефону не усыплять Termux и запустите QEMU:

```sh
termux-wake-lock
qemu-system-aarch64 -M virt -cpu cortex-a57 -smp 2 -m 2048 -nographic -monitor none -serial stdio -netdev user,id=net0,hostfwd=tcp:127.0.0.1:5555-:5556 -device virtio-net-device,netdev=net0 -device virtio-rng-device -kernel kernel-ranchu -initrd ramdisk.cpio -append "console=ttyAMA0 androidboot.console=ttyAMA0 earlycon=pl011,0x09000000 androidboot.hardware=ranchu androidboot.selinux=permissive loglevel=7" -drive file=vendor.img,format=raw,if=none,id=vendor,readonly=on -device virtio-blk-device,drive=vendor -drive file=userdata.img,format=raw,if=none,id=data,cache=writethrough -device virtio-blk-device,drive=data -drive file=cache.img,format=raw,if=none,id=cache,cache=writethrough -device virtio-blk-device,drive=cache -drive file=system.img,format=raw,if=none,id=sys,readonly=on -device virtio-blk-device,drive=sys
```

На телефоне загрузка может занять дольше, чем на компьютере. Дождитесь строки
`init: processing action (sys.boot_completed=1)`, затем подождите ещё около 2 минут.

5. Свайпните от левого края Termux и нажмите **New session** (второе окно терминала).
   В нём:

```sh
adb connect 127.0.0.1:5555
adb -s 127.0.0.1:5555 exec-out screencap -p > screen.png
termux-open screen.png
```

Так вы увидите рабочий стол на телефоне. Если `adb devices` пишет `offline`, сделайте
`adb disconnect 127.0.0.1:5555` и снова `adb connect 127.0.0.1:5555`.

Остановить QEMU: вернитесь в первое окно Termux и нажмите `Ctrl+C` (или закройте сессию).
Чтобы сбросить данные, удалите `userdata.img`, заново распакуйте `userdata.img.gz` и запустите QEMU.

---

## VMware и VirtualBox

Напрямую запустить наш образ в VMware или VirtualBox **нельзя**:

- Наш образ — ARM64 (aarch64) и рассчитан на виртуальную плату QEMU `virt`
  (отдельные ядро, ramdisk, диски `virtio-blk`).
- VirtualBox и VMware Workstation на обычных компьютерах (x86) не умеют запускать ARM64-системы.
- VMware Fusion на Apple Silicon тоже не запустит эти файлы напрямую: у них нет загрузчика
  и разметки диска для виртуальной машины VMware.

Рабочий способ: поставить внутри VMware/VirtualBox обычную Linux-машину (Ubuntu) и запустить в ней
QEMU по тем же шагам. Это будет очень медленно (программная эмуляция ARM на x86), но образ
загрузится. Быстрее запускать QEMU прямо на компьютере (см. раздел Windows).

### Шаги для Linux-машины в VMware/VirtualBox

1. Создайте виртуальную машину: Ubuntu 22.04/24.04 (64-bit), 4 ГБ ОЗУ или больше,
   2 ядра, диск 12 ГБ или больше. Установите Ubuntu как обычно.
2. В Ubuntu откройте терминал и установите пакеты:

```sh
sudo apt update
sudo apt install -y qemu-system-arm python3 gzip curl unzip android-tools-adb
```

Проверьте, что команда есть:

```sh
qemu-system-aarch64 --version
```

Если пакет `qemu-system-arm` не поставил эту команду, установите `sudo apt install -y qemu-system`.
3. Скачайте и распакуйте файлы:

```sh
mkdir -p ~/android81 && cd ~/android81
base=https://github.com/yandeswind-cpu/aosp8-build/releases/download/aosp8-parts
curl -L -O $base/boot.img
curl -L -O $base/recovery.img
curl -L -O $base/system.img.gz
curl -L -O $base/vendor.img.gz
curl -L -O $base/userdata.img.gz
curl -L -O $base/cache.img.gz
curl -L -O https://raw.githubusercontent.com/yandeswind-cpu/aosp8-build/main/tools/unpack_boot.py
for f in *.gz; do gzip -d "$f"; done
python3 unpack_boot.py boot.img
```

4. Запустите QEMU той же командой, что и для Windows, но с `qemu-system-aarch64` в начале:

```sh
qemu-system-aarch64 -M virt -cpu cortex-a57 -smp 2 -m 2048 -nographic -monitor none -serial stdio -netdev user,id=net0,hostfwd=tcp:127.0.0.1:5555-:5556 -device virtio-net-device,netdev=net0 -device virtio-rng-device -kernel kernel-ranchu -initrd ramdisk.cpio -append "console=ttyAMA0 androidboot.console=ttyAMA0 earlycon=pl011,0x09000000 androidboot.hardware=ranchu androidboot.selinux=permissive loglevel=7" -drive file=vendor.img,format=raw,if=none,id=vendor,readonly=on -device virtio-blk-device,drive=vendor -drive file=userdata.img,format=raw,if=none,id=data,cache=writethrough -device virtio-blk-device,drive=data -drive file=cache.img,format=raw,if=none,id=cache,cache=writethrough -device virtio-blk-device,drive=cache -drive file=system.img,format=raw,if=none,id=sys,readonly=on -device virtio-blk-device,drive=sys
```

5. Во втором терминале Ubuntu:

```sh
adb connect 127.0.0.1:5555
adb -s 127.0.0.1:5555 exec-out screencap -p > screen.png
```

Откройте `screen.png`. Если виртуальной машине мало памяти или медленно, увеличьте ей ОЗУ
до 6–8 ГБ.

---

## Коротко о файлах

| Файл | Что это | Куда идёт |
| --- | --- | --- |
| `boot.img` | ядро + ramdisk (наш) | распаковать в `kernel-ranchu` и `ramdisk.cpio`, потом `-kernel` и `-initrd` |
| `recovery.img` | то же, что `boot.img` (запасная копия) | то же самое |
| `system.img.gz` | наш system-образ | распаковать в `system.img`, подключить как `-drive ... -device virtio-blk-device` (vda) |
| `vendor.img.gz` | vendor с программной графикой | распаковать в `vendor.img` (vdd) |
| `userdata.img.gz` | чистые данные | распаковать в `userdata.img` (vdc) |
| `cache.img.gz` | cache | распаковать в `cache.img` (vdb) |

Если после загрузки экран чёрный — подождите ещё 1–2 минуты: графический вывод программный и
начинает работать не сразу. Если `adb` не подключается, проверьте, что QEMU запущен с параметром
`hostfwd=tcp:127.0.0.1:5555-:5556` и что вы выполнили `adb connect 127.0.0.1:5555` заново.
