# Ядро для Xiaomi Mi 10 Pro (cmi) + KernelSU-Next

Готовый пайплайн сборки кастомного ядра для **Mi 10 Pro (кодовое имя `cmi`)** с интегрированным **KernelSU-Next**. Сборка идёт в **GitHub Actions** (Linux), результат — zip для AnyKernel3, который можно прошить в TWRP или через приложение-прошивальщик.

За основу взято ядро **n0kernel** (`EmanuelCN/kernel_xiaomi_sm8250`, ветка `miui`) — оно поддерживает `cmi`, собирает Wi-Fi-драйвер внутрь ядра и уже содержит все нужные для Xiaomi патчи.

> ⚠️ **Это не готовый boot.img.** Здесь лежит только сборочный проект. Образ ядра появится после запуска workflow в вашем репозитории на GitHub.

---

## Что получится

```
n0kernel-cmi-KSU-Next-ГГГГММДД-ЧЧММ.zip   ← прошивать этот файл
Image-dtb                                  ← само ядро (для отладки)
```

Внутри zip — ядро + AnyKernel3-скрипт, который заменяет только ядро в разделе `boot`, сохраняя ваш ramdisk и данные.

---

## Требования

1. Аккаунт GitHub.
2. Разблокированный загрузчик на Mi 10 Pro.
3. Установленный TWRP (или приложение для прошивки ядер, например Kernel Flasher / Franco Kernel Manager).
4. **Резервная копия stock `boot.img`** вашей текущей прошивки — обязательно.

---

## Быстрый старт

1. Создайте на GitHub пустой репозиторий (можно приватный).
2. Загрузите туда содержимое этой папки:
   ```bash
   git init
   git add .
   git commit -m "cmi kernel + KernelSU-Next"
   git branch -M main
   git remote add origin https://github.com/ВАШ_НИК/ВАШ_РЕПО.git
   git push -u origin main
   ```
3. Откройте репозиторий → вкладка **Actions** → выберите **Build cmi kernel + KernelSU-Next** → **Run workflow**.
4. Оставьте значения по умолчанию и нажмите **Run workflow**.
5. Через ~30–60 минут в разделе **Artifacts** появится `cmi-kernel-ksu-next` — скачайте и распакуйте zip.

Сборка также запускается автоматически при пуше тега вида `v1.0` и публикует Release.

---

## Параметры workflow

| Параметр | По умолчанию | Описание |
|---|---|---|
| `kernel_repo` | `EmanuelCN/kernel_xiaomi_sm8250` | Репозиторий исходников ядра |
| `kernel_branch` | `miui` | Ветка (n0kernel: `miui` — для MIUI/stock vendor) |
| `defconfig` | `vendor/cmi_defconfig` | Defconfig устройства |
| `config_fragments` | пусто | Доп. фрагменты конфига через пробел |
| `ksu_tag` | `v3.4.0-legacy` | Тег KernelSU-Next. Для ядра 4.19 нужен **`*-legacy`** |
| `hook_mode` | `syscall_table` | `syscall_table` (рекомендуется для 4.19) или `kprobes` |
| `image_name` | `auto` | Имя образа; `auto` определяет по `.config` |
| `device` | `cmi` | Кодовое имя устройства |

### Почему `-legacy`?

KernelSU-Next делит поддержку ядер:

- **5.10+ (GKI 2.0)** — обычные теги (`v3.4.2` и т.п.).
- **4.19–5.4 (GKI 1.0)** — встроенный драйвер; для старых ядер нужны теги **`vX.Y.Z-legacy`**.
- У нас ядро **4.19**, поэтому используется `v3.4.0-legacy`.

Режим `syscall_table` патчит таблицу системных вызовов и рассчитан как раз на non-GKI ядра (≥ 4.17). Режим `kprobes` — запасной вариант, если первый не заведётся.

---

## Прошивка

1. Скачайте и распакуйте артефакт — внутри `*.zip`.
2. Загрузитесь в **TWRP** → **Install** → выберите zip → свайп для прошивки.
   - Либо в приложении-прошивальщике выберите «прошить zip / AnyKernel».
3. Перезагрузитесь в систему.
4. Установите **KernelSU-Next Manager** (APK) из [релизов KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next/releases) — версия **3.4.x**.
5. Откройте менеджер: он должен показать статус «работает» и версию ядра.

> Не ставьте Magisk одновременно с KernelSU — они конфликтуют. Если Magisk был установлен, сначала верните stock `boot.img`.

---

## Если устройство не загрузилось

Ничего страшного, если есть бэкап:

1. Зайдите в TWRP → **Restore** → восстановите `boot`.
2. Или прошейте stock `boot.img` через fastboot:
   ```bash
   fastboot flash boot boot.img
   fastboot reboot
   ```
3. После этого можно менять параметры сборки (ветку, тег KSU, режим хуков) и пробовать снова.

---

## Другое базовое ядро

Проект не привязан жёстко к n0kernel. Пример для **Optimus** (`UtsavBalar1231/kernel_xiaomi_sm8250`):

- `kernel_repo`: `UtsavBalar1231/kernel_xiaomi_sm8250`
- `kernel_branch`: `android14-stable`
- `defconfig`: `vendor/kona_defconfig`
- `config_fragments`: `vendor/xiaomi/xiaomi-kona-common.config vendor/xiaomi/cmi.config`

Скрипт сам смержит фрагменты, включит `CONFIG_KSU`, `CONFIG_KALLSYMS_ALL` и нужный режим хуков, а имя образа определит по `.config` (`Image-dtb`, `Image.gz-dtb` и т.д.).

Если берёте дерево, где KernelSU уже был встроен (например, ветки n0kernel), скрипт сначала удалит старую интеграцию и подключит KernelSU-Next заново.

---

## Как это работает

1. `scripts/build.sh` клонирует ядро (shallow, одна ветка).
2. Удаляет старую интеграцию KernelSU из `drivers/Makefile` / `drivers/Kconfig`.
3. Клонирует KernelSU-Next нужного тега и делает симлинк `drivers/kernelsu → ../KernelSU-Next/kernel`.
4. Готовит clang-14/LLVM и кросс-компиляторы.
5. Применяет defconfig (+ фрагменты) и включает:
   - `CONFIG_KSU=y`
   - `CONFIG_KALLSYMS_ALL=y` (нужен для поиска `sys_call_table`)
   - `CONFIG_KSU_SYSCALL_TABLE_HOOK=y` (или `KSU_KPROBES_HOOK`)
6. Собирает `dtbs` и образ ядра.
7. Пакует `Image-dtb` + `anykernel/anykernel.sh` в zip AnyKernel3.

Сам AnyKernel3 (`osm0sis/AnyKernel3`) скачивается во время сборки, в репозитории он не хранится.

---

## Ограничения и нюансы

- **Сборка только под Linux.** На Windows нативно ядро Android не собрать; для этого и нужен GitHub Actions.
- **Ядро 4.19** — не GKI, поэтому обязателен тег `*-legacy` и встроенный драйвер KSU.
- Ветка `miui` рассчитана на MIUI/stock vendor. Для AOSP-прошивок подбирайте ветку/репозиторий под свою ROM.
- Wi-Fi на ветке `miui` встроен в ядро (`CONFIG_QCA_CLD_WLAN=y`), отдельный `wlan.ko` прошивать не нужно.
- Скрипт не трогает `dtbo` и `vendor` — прошивается только `boot`.
- Если меняете ядро/ветку, проверяйте, что в дереве есть нужный defconfig и правила сборки dtb для `cmi`.
