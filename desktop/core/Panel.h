#pragma once
#include <QQuickView>
#include "Media.h"
#include "Diagnostics.h"
#include "Tray.h"
#include "Widgets.h"
#include "Downloads.h"
#include "Updater.h"
#include "SystemState.h"
#include "PlaybackClock.h"
#include "IslandMotion.h"
#include "storage/Profile.h"

class Panel final : public QQuickView {
    Q_OBJECT
    Q_PROPERTY(bool presented READ isExposed NOTIFY presentedChanged)
public:
    explicit Panel(const Paths &paths);
    ~Panel() override;
    Profile profile;
    Diagnostics diagnostics;
    Artwork *artwork;
    Media media;
    SystemState systemState;
    PlaybackClock clock;
    IslandMotion motion;
    Tray files;
    Widgets widgets;
    Downloads downloads;
    Updater updater;
    void load();
    Q_INVOKABLE bool startsAtLogin() const;
    Q_INVOKABLE bool legacyStartsAtLogin() const;
    Q_INVOKABLE bool setStartup(bool enabled);
    Q_INVOKABLE void quit();
    Q_INVOKABLE void openData();
    void showSettings();
    void place();
    void trackScreen(QScreen *screen);
signals:
    void presentedChanged();
private:
    bool event(QEvent *event) override;
    void syncMask();
    QMetaObject::Connection m_workArea;
    QRectF m_lastRect;
    qreal m_lastTop = -1, m_lastBottom = -1;
};
