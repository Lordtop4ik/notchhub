"""Russian UI strings for Linux. Stored values and media metadata stay unchanged."""

from .diagnostics import NOTICE

RU = {
    "NotchHub Settings": "Настройки NotchHub",
    "Two drop zones (Clipboard and Tray)": "Две зоны перетаскивания (буфер и Tray)",
    "Configure khal for events": "Для событий настройте khal",
    "Calendar unavailable": "Календарь недоступен", "No events": "Нет событий",
    "General": "Основные", "Appearance": "Оформление", "Updates": "Обновления",
    "Language": "Язык", "Reset All": "Сбросить всё", "Done": "Готово",
    "Expand notch automatically on mouse hover": "Раскрывать при наведении",
    "Open Tray tab automatically when files are stored": "Открывать Tray при наличии файлов",
    "Launch NotchHub automatically at login": "Запускать при входе в систему",
    "Show live Downloads speed banner": "Показывать скорость загрузок",
    "Show battery in the expanded header": "Показывать заряд батареи",
    "Top Offset (GNOME bar):": "Отступ сверху (GNOME)",
    "Hover delay": "Задержка при наведении",
    "Notch width adjustment": "Изменение ширины",
    "Content padding": "Боковые отступы",
    "Volume step": "Шаг громкости", "Brightness step": "Шаг яркости",
    "Scroll on the collapsed notch for volume. Hold Shift for brightness, Ctrl for fine steps.":
        "Прокрутка над вырезом меняет громкость. Удерживайте Shift для яркости, Ctrl для точной настройки.",
    "Faster opening and closing": "Быстрая анимация",
    "Show track details on hover": "Сведения о треке при наведении",
    "Show brightness changes": "Показывать изменение яркости",
    "Include external brightness changes": "Учитывать изменения яркости вне NotchHub",
    "Show music in collapsed notch": "Музыка в свёрнутом виде",
    "Show timer in collapsed notch": "Таймер в свёрнутом виде",
    "Show Tray count in collapsed notch": "Количество файлов в свёрнутом виде",
    "Show volume indicator": "Индикатор громкости",
    "Check GitHub daily for updates": "Ежедневно проверять обновления на GitHub",
    "Crash reports": "Отчёты о сбоях", "Usage analytics": "Аналитика использования",
    NOTICE: "Без Sentry отчёты о сбоях остаются на устройстве. PostHog считает запуски, обновления и "
            "использование функций со случайным ID установки, который сбрасывается при отключении аналитики. При включении обеих опций также считает "
            "сбои. Пути и содержимое файлов не отправляются.",
    "Player Style:": "Стиль плеера", "Cover Corner Radius:": "Скругление обложки",
    "Accent Color:": "Акцентный цвет", "Visualizer Style:": "Визуализатор",
    "Colored visualizer effects": "Цветной визуализатор", "Ambient artwork glow": "Подсветка обложки",
    "Show clock when the notch is idle": "Часы в режиме ожидания",
    "Show date with idle clock": "Показывать дату рядом с часами",
    "Clock font size:": "Размер шрифта часов",
    "Capture desktop notifications": "Показывать уведомления",
    "Notifications": "Уведомления", "Alerts": "Уведы", "Open Alerts": "Открыть уведомления",
    "No notifications yet": "Пока нет уведомлений",
    "Show playback slider and track times": "Полоса перемотки и время трека",
    "Notch Opacity:": "Непрозрачность",
    "Classic": "Классика", "Vinyl": "Винил", "Blue": "Синий", "Indigo": "Индиго",
    "Purple": "Фиолетовый", "Pink": "Розовый", "Mint": "Мятный", "Amber": "Янтарный",
    "bars": "Полосы", "spectrograph": "Аудиоспектрограф", "wave": "Волна", "circle": "Пульсирующий круг",
    "Enable Nook tab": "Включить вкладку Nook", "Mirror in Nook (uses camera)": "Зеркало в Nook (камера)",
    "Music Player (MPRIS)": "Плеер (MPRIS)", "Clock & Week Calendar": "Часы и календарь",
    "Countdown Timer": "Таймеры", "Quick Notes": "Заметки", "Quick Tasks": "Задачи",
    "Clipboard History": "История буфера обмена", "Quick Actions": "Быстрые действия",
    "Download verified updates in the background": "Загружать обновления в фоне с проверкой",
    "Check for updates": "Проверить обновления", "Restart NotchHub": "Перезапустить NotchHub",
    "Install": "Установить",
    "Linux previews come from GitHub Releases. Installation requires system authorization. Daily checks can be changed in General.":
        "Предварительные версии для Linux загружаются с GitHub Releases. Установку нужно подтвердить в системе. "
        "Ежедневную проверку можно отключить в основных настройках.",
    "Check for the latest Linux preview.": "Проверьте наличие новой версии для Linux.",
    "Checking GitHub Releases…": "Проверяем GitHub Releases…",
    "No newer Linux preview is available.": "Установлена последняя версия для Linux.",
    "Daily checks are off.": "Ежедневная проверка отключена.",
    "Could not reach GitHub Releases. Try again later.": "GitHub Releases недоступен. Повторите позже.",
    "Could not verify the Linux release information.": "Не удалось проверить сведения о выпуске.",
    "Download failed or checksum mismatch. Nothing was installed.": "Ошибка загрузки или проверки файла. Обновление не установлено.",
    "Approve the update in the system dialog. Keep NotchHub open.": "Подтвердите установку в системном окне. Не закрывайте NotchHub.",
    "Installation cancelled or not authorized.": "Установка отменена или запрещена.",
    "Installation failed. Close other package managers and try again.": "Закройте другие менеджеры пакетов и повторите установку.",
    "Restart failed. Reopen NotchHub from the applications menu.": "Не удалось перезапустить. Откройте NotchHub из меню приложений.",
    "Automatic download cancelled.": "Автоматическая загрузка отменена.",
    "Cannot save the update. Check free disk space and try again.": "Не удалось сохранить обновление. Проверьте свободное место на диске.",
    "Cannot start the system installer. Check that pkexec is installed.": "Не удалось запустить системный установщик. Проверьте наличие pkexec.",
    "Toggle Notch": "Раскрыть или свернуть", "Open Nook": "Открыть Nook", "Open File Tray": "Открыть Tray",
    "Open Mirror": "Открыть зеркало", "Lock Open": "Закрепить", "Settings…": "Настройки…",
    "Check for Updates…": "Проверить обновления…", "Quit NotchHub": "Выйти из NotchHub",
    "Mirror": "Зеркало", "Nothing Playing": "Нет музыки", "Unknown Track": "Без названия",
    "Start music in a player": "Включите музыку в плеере", "Unknown Artist": "Неизвестный исполнитель",
    "Enable widgets in Settings to fill your Nook": "Включите виджеты в настройках Nook",
    "Notes": "Заметки", "Tasks": "Задачи", "Clipboard": "Буфер обмена", "Clear": "Очистить",
    "Jot something down…": "Запишите что-нибудь…", "Add a task…": "Добавить задачу…",
    "Copy text to see history": "Скопируйте текст для истории", "Choose a duration and press +": "Задайте время и нажмите +",
    "+ Add": "+ Файлы", "+ Add Files": "+ Файлы", "Copy": "Копировать", "Open": "Открыть", "Remove": "Убрать",
    "Drop files here or paste with Ctrl+V": "Перетащите файлы сюда или нажмите Ctrl+V",
    "Tray is empty": "Tray пуст", "📷 Screenshot": "📷 Снимок", "📁 Downloads": "📁 Загрузки", "🗂 Open Tray": "🗂 Открыть Tray",
}


def tr(text, language):
    if language != "ru":
        return text
    if text.startswith("Downloading "):
        return text.replace("Downloading ", "Загрузка ", 1)
    if text.startswith("Linux preview ") and text.endswith(" is available."):
        return f"Доступна версия {text.split()[2]} для Linux."
    if text.startswith("Linux ") and " downloaded and verified." in text:
        return f"Версия {text.split()[1]} загружена и проверена. Можно установить."
    if text.startswith("Installed ") and "Restart NotchHub" in text:
        return f"Установлена версия {text.split()[1]} Перезапустите NotchHub."
    return RU.get(text, text)
