import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: prefsWindow
    objectName: "preferences"
    transientParent: null
    property var prefs: profile.values
    readonly property bool ru: prefs.language === "ru"
    property color accent
    property int page: 0
    property bool startupError: false
    property bool startsAtLogin: false
    property bool oldStartup: false
    signal migrateTray()
    flags: Qt.Window | Qt.WindowTitleHint | Qt.WindowCloseButtonHint | Qt.WindowMinimizeButtonHint
    color: "#17171b"
    title: ru ? "Настройки NotchHub" : "NotchHub Settings"
    width: Math.min(730, Screen.width - 30)
    height: Math.min(560, Screen.height - 60)
    minimumHeight: 360
    minimumWidth: 550
    function present() {
        diagnostics.settingsOpened()
        startsAtLogin = host.startsAtLogin()
        oldStartup = host.legacyStartsAtLogin()
        visibility = Window.Windowed
        raise()
        requestActivate()
    }
    Shortcut { sequence: "Escape"; onActivated: prefsWindow.hide() }
    readonly property var pages: ru ? ["Основные","Внешний вид","Индикаторы","Виджеты","Данные и версия"]
                                    : ["General","Appearance","Live activities","Widgets","Data and version"]

    component LabelText: Text {
        color: "#ededf2"; font.pixelSize: 13
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.WordWrap
    }
    component Caption: LabelText {
        width: parent.width; color: "#acaeb5"; font.pixelSize: 12
        topPadding: 6; bottomPadding: 6
    }
    component Section: LabelText {
        font.weight: Font.DemiBold
        font.pixelSize: 14; color: "white"
        topPadding: 16; bottomPadding: 8
    }
    component SettingRow: Rectangle {
        property string label
        width: parent.width; height: 42; radius: 9
        color: "#242429"
        LabelText {
            x: 13; height: parent.height; width: parent.width-145
            text: parent.label
        }
    }
    component Toggle: SettingRow {
        id: option
        required property string key
        readonly property bool currentValue: key === "launch_at_login" ? prefsWindow.startsAtLogin : Boolean(prefsWindow.prefs[key])
        Switch {
            id: control
            anchors.right: parent.right; anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            checked: option.currentValue
            Accessible.name: option.label
            indicator: Rectangle {
                implicitWidth: 37; implicitHeight: 22; radius: 11
                color: control.checked ? prefsWindow.accent : "#545459"
                Rectangle {
                    x: control.checked ? 17 : 2; y: 2; width: 18; height: 18; radius: 9; color: "white"
                    Behavior on x { NumberAnimation { duration: 130 } }
                }
            }
            onToggled: {
                if (option.key === "launch_at_login") {
                    prefsWindow.startupError = !host.setStartup(checked)
                    prefsWindow.startsAtLogin = host.startsAtLogin()
                } else profile.setValue(option.key,checked)
                checked = Qt.binding(() => option.currentValue)
            }
        }
    }
    component Choice: SettingRow {
        id: option
        required property string key
        property var options
        property var names: options
        ComboBox {
            id: choice
            width: 132; height: 29
            anchors.right: parent.right; anchors.rightMargin: 9
            anchors.verticalCenter: parent.verticalCenter
            Accessible.name: option.label
            model: option.names
            currentIndex: option.options.indexOf(prefsWindow.prefs[option.key])
            onActivated: profile.setValue(option.key,option.options[currentIndex])
            font.pixelSize: 12
            indicator: Glyph { width: 12; x: choice.width-20; y: 9; rotation: 90; ink: "#c0c0c5"; name: "right" }
            contentItem: LabelText {
                leftPadding: 5; text: choice.displayText; font.pixelSize: 12
            }
            background: Rectangle { color: "#37373e"; radius: 7 }
        }
    }
    component Amount: SettingRow {
        id: option
        required property string key
        required property int low
        required property int high
        property int factor: 1
        property string suffix: ""
        SpinBox {
            id: spin
            anchors.right: parent.right; anchors.rightMargin: 9
            anchors.verticalCenter: parent.verticalCenter
            width: 132; height: 29; editable: true
            Accessible.name: option.label
            from: option.low; to: option.high
            value: Math.round(prefsWindow.prefs[option.key] * option.factor)
            textFromValue: (n,l) => (n/option.factor).toLocaleString(l,"f",option.factor === 100 ? 2 : 0) + option.suffix
            valueFromText: (s,l) => Math.round(Number.fromLocaleString(l,s.replace(option.suffix,"").trim())*option.factor)
            onValueModified: profile.setValue(option.key,value/option.factor)
            up.indicator: Rectangle {
                x: spin.width-27; width: 27; height: spin.height; radius: 7
                color: spin.up.pressed ? "#606066" : "#47474e"
                Glyph { anchors.centerIn: parent; name: "plus"; width: 15 }
            }
            down.indicator: Rectangle {
                width: 27; height: spin.height; radius: 7
                color: spin.down.pressed ? "#606066" : "#47474e"
                Rectangle { anchors.centerIn: parent; width: 9; height: 1.5; color: "white" }
            }
            contentItem: TextInput {
                text: spin.displayText; color: "white"; font.pixelSize: 12
                verticalAlignment: Text.AlignVCenter; horizontalAlignment: Text.AlignHCenter
                selectByMouse: true; inputMethodHints: Qt.ImhFormattedNumbersOnly
            }
            background: Rectangle { color: "#37373e"; radius: 7 }
        }
    }

    Rectangle {
        id: sidebar
        color: "#1e1e23"; width: 178; height: parent.height
        Column {
            x: 13; y: 22; spacing: 5
            LabelText { text: "NotchHub"; font.weight: Font.Bold; font.pixelSize: 20; height: 46; leftPadding: 10 }
            Repeater {
                model: prefsWindow.pages
                delegate: Rectangle {
                    id: nav
                    required property string modelData
                    required property int index
                    width: 152; height: 34; radius: 9
                    color: index === prefsWindow.page ? prefsWindow.accent : (point.hovered ? "#333338" : "transparent")
                    LabelText { text: nav.modelData; anchors.verticalCenter: parent.verticalCenter; x: 10 }
                    HoverHandler { id: point }
                    TapHandler { onTapped: prefsWindow.page = nav.index }
                }
            }
        }
        ActionButton {
            anchors.bottom: parent.bottom; anchors.bottomMargin: 15; x: 13
            text: prefsWindow.ru ? "Выйти из NotchHub" : "Quit NotchHub"
            ink: "#c5c6cc"; fontSize: 12; onClicked: host.quit()
        }
    }
    ScrollView {
        id: panel
        anchors.left: sidebar.right; anchors.right: parent.right
        anchors.top: parent.top; anchors.bottom: parent.bottom
        anchors.margins: 22
        contentWidth: availableWidth
        clip: true
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        Connections { target: prefsWindow; function onPageChanged() { panel.contentItem.contentY = 0 } }
        Column {
            width: panel.availableWidth-10; spacing: 3
            LabelText {
                height: 46; text: prefsWindow.pages[prefsWindow.page]
                font.weight: Font.Bold; font.pixelSize: 21
            }
            Column {
                width: parent.width; spacing: 3; visible: prefsWindow.page === 0
                Choice { label: ru ? "Язык" : "Language"; key: "language"; options: ["en","ru"]; names: ["English","Русский"] }
                Section { text: ru ? "Конфиденциальность" : "Privacy" }
                Toggle { label: ru ? "Отчёты о сбоях" : "Crash reports"; key: "crashes" }
                Caption {
                    text: ru ? "На устройстве хранятся до 10 отчётов со стеком и последними действиями. Отключение удалит их."
                             : "Up to 10 reports with stack frames and recent actions stay on this device. Turning this off deletes them."
                }
                Caption {
                    visible: prefs.crashes && !diagnostics.recording
                    text: ru ? "Не удалось включить запись отчётов." : "Could not start crash recording."
                }
                ActionButton {
                    visible: diagnostics.recording
                    text: (ru ? "Папка отчётов" : "Reports folder") + " (" + diagnostics.reports + ")"
                    backgroundColor: "#303035"; onClicked: diagnostics.openReports()
                }
                Toggle {
                    label: ru ? "Статистика использования" : "Usage analytics"; key: "analytics"
                    enabled: diagnostics.configured; opacity: enabled ? 1 : 0.5
                }
                Caption {
                    text: !diagnostics.configured
                        ? (ru ? "В этой сборке статистика не отправляется." : "This build does not send analytics.")
                        : (ru ? "PostHog получает события запуска, обновлений и использования функций со случайным ID, а при включённых отчётах — факт сбоя. Пути, содержимое файлов и стек не отправляются. Отключение сбрасывает ID."
                              : "PostHog receives launches, updates and feature events with a random ID. With reports on, it also counts crashes. No paths, file contents or stack traces are sent. Turning analytics off resets the ID.")
                }
                Section { text: ru ? "Поведение острова" : "Island behavior" }
                Toggle { label: ru ? "Запускать при входе" : "Launch at login"; key: "launch_at_login" }
                Caption { visible: startupError; text: ru ? "Не удалось изменить автозапуск" : "Could not change startup settings" }
                Caption {
                    visible: prefsWindow.oldStartup
                    text: ru ? "У прежней версии NotchHub включён автозапуск. Отключите его в старой версии, чтобы при входе не открывались обе панели."
                             : "The previous NotchHub is set to start at login. Turn that off in the old app to avoid opening both panels."
                }
                Toggle { label: ru ? "Открывать при наведении" : "Open on hover"; key: "hover_to_open" }
                Amount { label: ru ? "Задержка открытия" : "Hover delay"; key: "hover_open_delay_ms"; low: 0; high: 3000; suffix: ru ? " мс" : " ms" }
                Toggle { label: ru ? "Скрывать остров в полноэкранном режиме" : "Hide island in full screen"; key: "hide_in_fullscreen" }
                Toggle { label: ru ? "Ускоренные переходы" : "Faster transitions"; key: "snappy" }
                Toggle { label: ru ? "Показывать вкладку Nook" : "Show Nook tab"; key: "enable_nook" }
                Toggle { label: ru ? "Две зоны сброса" : "Share and Tray drop zones"; key: "dual_drop" }
                Toggle { label: ru ? "Открывать Tray после добавления" : "Show Tray after drop"; key: "auto_open_tray_on_files" }
                Section { text: ru ? "Прокрутка над островом" : "Scroll over the island" }
                Amount { label: ru ? "Шаг громкости" : "Volume step"; key: "volume_step"; low: 100; high: 10000; factor: 100; suffix: "%" }
                Amount { label: ru ? "Шаг яркости с Shift" : "Brightness step with Shift"; key: "brightness_step"; low: 100; high: 10000; factor: 100; suffix: "%" }
                Toggle { label: ru ? "Яркость всех дисплеев" : "Adjust all displays"; key: "brightness_all" }
                Caption { text: ru ? "Удерживайте Ctrl для четверти шага." : "Hold Ctrl for quarter steps." }
            }
            Column {
                width: parent.width; spacing: 3; visible: prefsWindow.page === 1
                Choice { label: ru ? "Плеер" : "Player"; key: "player_style"; options: ["classic","vinyl"]; names: ru ? ["Классика","Винил"] : ["Classic","Vinyl"] }
                Choice {
                    label: ru ? "Акцент" : "Accent"; key: "accent_theme"
                    options: ["Blue","Indigo","Purple","Pink","Mint","Amber"]
                    names: ru ? ["Синий","Индиго","Пурпурный","Розовый","Мятный","Янтарный"] : options
                }
                Choice {
                    label: ru ? "Визуализатор" : "Visualizer"; key: "visualizer_style"
                    options: ["bars","wave","spectrograph","circle"]
                    names: ru ? ["Столбцы","Волна","Спектр","Кольцо"] : ["Bars","Wave","Spectrum","Ring"]
                }
                Toggle { label: ru ? "Цветной визуализатор" : "Colored visualizer"; key: "colored_visualizer" }
                Toggle { label: ru ? "Свечение обложки" : "Artwork glow"; key: "ambient_glow" }
                Amount { label: ru ? "Скругление обложки" : "Artwork radius"; key: "artwork_corner_radius"; low: 0; high: 10 }
                Amount { label: ru ? "Поправка ширины" : "Width offset"; key: "width_offset"; low: -60; high: 120 }
                Amount { label: ru ? "Отступ сверху" : "Top offset"; key: "top_offset_px"; low: 0; high: 100 }
                Amount { label: ru ? "Внутренние отступы" : "Padding"; key: "content_padding"; low: 8; high: 24 }
                Amount { label: ru ? "Непрозрачность (0,70–1)" : "Opacity (0.70–1)"; key: "glass_opacity"; low: 70; high: 100; factor: 100 }
            }
            Column {
                width: parent.width; spacing: 3; visible: prefsWindow.page === 2
                Toggle { label: ru ? "Музыка" : "Music"; key: "live_music" }
                Toggle { label: ru ? "Название трека" : "Song preview"; key: "song_preview" }
                Toggle { label: ru ? "Полоса воспроизведения" : "Playback slider"; key: "show_track_progress" }
                Toggle { label: ru ? "Обратный отсчёт" : "Countdown"; key: "live_timer" }
                Toggle { label: ru ? "Количество файлов в Tray" : "Tray count"; key: "live_tray_badge" }
                Toggle { label: ru ? "Громкость" : "Volume"; key: "show_volume_hud" }
                Toggle { label: ru ? "Яркость" : "Brightness"; key: "brightness_hud" }
                Toggle { label: ru ? "Батарея" : "Battery"; key: "show_battery_hud" }
                Toggle { label: ru ? "Часы в простое" : "Clock when idle"; key: "show_idle_clock" }
                Toggle { label: ru ? "Прогресс загрузок" : "Download progress"; key: "show_downloads_banner" }
            }
            Column {
                width: parent.width; spacing: 3; visible: prefsWindow.page === 3
                Repeater {
                    model: ["music","mirror","calendar","notes","timer","tasks","clipboard","actions"]
                    Toggle {
                        required property int index
                        required property string modelData
                        key: "widget_" + modelData
                        label: (prefsWindow.ru ? ["Плеер","Зеркало","Календарь","Заметки","Таймер","Задачи","Буфер обмена","Быстрые действия"]
                                               : ["Player","Mirror","Calendar","Notes","Timer","Tasks","Clipboard","Quick actions"])[index]
                    }
                }
                Caption {
                    text: ru ? "Зеркало включает камеру только по нажатию. История буфера остаётся в памяти до выхода или отключения виджета."
                             : "Click Mirror to start the camera. Clipboard history stays in memory until you quit or disable the widget."
                }
            }
            Column {
                width: parent.width; spacing: 3; visible: prefsWindow.page === 4
                Section { text: "NotchHub Desktop " + updater.installed }
                Toggle { label: ru ? "Проверять обновления" : "Check for updates"; key: "updates" }
                Toggle { label: ru ? "Загружать автоматически" : "Download automatically"; key: "auto_download"; enabled: prefs.updates; opacity: enabled ? 1 : 0.5 }
                Caption {
                    text: ({
                        idle: ru ? "Перед установкой всегда требуется подтверждение." : "Installation always requires confirmation.",
                        current: ru ? "Новых пакетов для этой системы нет." : "No newer package for this system.",
                        checking: ru ? "Проверяем обновления…" : "Checking…",
                        downloading: ru ? "Загружаем обновление…" : "Downloading…",
                        available: (ru ? "Доступно обновление " : "Update available ") + updater.version,
                        ready: (ru ? "Пакет проверен. Установить версию " : "Package verified. Install version ") + updater.version + "?",
                        verifying: ru ? "Повторная проверка SHA-256…" : "Verifying SHA-256…",
                        installing: ru ? "Установка…" : "Installing…",
                        installed: ru ? "Обновление установлено. Перезапустите NotchHub." : "Installed. Restart NotchHub.",
                        imageError: ru ? "Не удалось заменить AppImage. Проверьте права на папку и свободное место, затем загрузите файл заново." : "Could not replace the AppImage. Check folder permissions and free space, then download again.",
                        error: ru ? "Ошибка проверки или установки. Попробуйте ещё раз." : "Check or installation failed. Try again."
                    })[updater.state] || ""
                }
                ActionButton {
                    visible: ["idle","current","error","imageError","available","ready"].indexOf(updater.state) >= 0
                    backgroundColor: prefsWindow.accent
                    text: updater.state === "available" ? (ru ? "Загрузить" : "Download") :
                          updater.state === "ready" ? (ru ? "Подтвердить установку" : "Confirm installation")
                                                     : (ru ? "Проверить обновления" : "Check for updates")
                    onClicked: {
                        if (updater.state === "available") updater.download()
                        else if (updater.state === "ready") updater.install()
                        else updater.check()
                    }
                }
                Section { text: ru ? "Данные" : "Data" }
                Caption {
                    text: ru ? "Настройки, заметки и задачи хранятся на устройстве. Параметры конфиденциальности доступны в разделе «Основные»."
                             : "Settings, notes and tasks stay on this device. See General for privacy settings."
                }
                ActionButton { text: ru ? "Папка данных" : "Data folder"; backgroundColor: "#303035"; onClicked: host.openData() }
                Caption {
                    visible: profile.problems.length > 0
                    text: (ru ? "Ошибка чтения или записи. Проверьте " : "Read or write error. Check ") + profile.problems.join(", ")
                }
                ActionButton {
                    objectName: "importTray"
                    visible: files.legacyAvailable
                    text: (ru ? "Перенести прежний Tray · " : "Import old Tray · ") + files.legacySize
                    backgroundColor: prefsWindow.accent
                    onClicked: { prefsWindow.hide(); prefsWindow.migrateTray() }
                }
            }
        }
    }
}
