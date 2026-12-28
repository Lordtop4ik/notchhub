#include "Panel.h"
#include "Artwork.h"
#include <QDragEnterEvent>
#include <QMimeData>
#include <QQmlEngine>
#include "Geometry.h"
#include "platform/Window.h"
#include <QGuiApplication>
#include "platform/Startup.h"
#include <QDesktopServices>
#include <QStandardPaths>
#include <QQmlContext>
#include <QQuickItem>
#include <QScreen>

Panel::Panel(const Paths &paths)
    : profile(paths), diagnostics(profile, paths.home), artwork(new Artwork), media(artwork), systemState(&profile), files(paths,this), widgets(profile), updater(profile)
{
    engine()->addImageProvider("artwork", artwork);
    rootContext()->setContextProperty("profile", &profile);
    rootContext()->setContextProperty("diagnostics", &diagnostics);
    connect(&files,&Tray::added,this,[this] { diagnostics.record(Diagnostics::TrayAdd); });
    connect(&updater,&Updater::changed,this,[this] {
        if (updater.state() == "checking") diagnostics.record(Diagnostics::Check);
    });
    rootContext()->setContextProperty("media", &media);
    rootContext()->setContextProperty("systemState", &systemState);
    rootContext()->setContextProperty("cadence", &clock);
    rootContext()->setContextProperty("motion", &motion);
    rootContext()->setContextProperty("host", this);
    rootContext()->setContextProperty("files", &files);
    rootContext()->setContextProperty("widgets", &widgets);
    rootContext()->setContextProperty("downloads", &downloads);
    rootContext()->setContextProperty("updater", &updater);
    connect(&widgets, &Widgets::finished, this, [this] {
        systemState.notify(profile.values()["language"] == "ru" ? "Время вышло" : "Time is up");
    });
    connect(&profile, &Profile::optionChanged, this, [this](const QString &key) {
        if (key == "hide_in_fullscreen")
            Platform::fullscreenPolicy(this, profile.enabled(key));
        if (key == "top_offset_px" || key == "hide_in_fullscreen") place();
    });
    setColor(Qt::transparent);
    setResizeMode(QQuickView::SizeRootObjectToView);
    Platform::prepare(this);
    Platform::fullscreenPolicy(this, profile.enabled("hide_in_fullscreen"));
    connect(qGuiApp, &QGuiApplication::primaryScreenChanged, this, &Panel::trackScreen);
    connect(this, &QQuickWindow::afterAnimating, this, &Panel::syncMask);
    connect(qGuiApp, &QGuiApplication::applicationStateChanged, this, &Panel::place);
    trackScreen(QGuiApplication::primaryScreen());
}

Panel::~Panel()
{
    setSource({});
}

void Panel::load()
{
    setSource(QUrl("qrc:/ui/Island.qml"));
    syncMask();
}

void Panel::place()
{
    Platform::place(this, profile.values()["top_offset_px"].toInt(), profile.enabled("hide_in_fullscreen"));
}

void Panel::trackScreen(QScreen *screen)
{
    disconnect(m_workArea);
    if (screen)
        m_workArea = connect(screen, &QScreen::availableGeometryChanged, this, &Panel::place);
    place();
}

void Panel::syncMask()
{
    auto *root = rootObject();
    if (!root)
        return;
    const auto rect = root->property("islandRect").toRectF();
    if (rect.isEmpty())
        return;
    const auto top = root->property("topRadius").toReal();
    const auto bottom = root->property("bottomRadius").toReal();
    if (m_lastRect == rect && m_lastTop == top && m_lastBottom == bottom)
        return;
    m_lastRect = rect;
    m_lastTop = top;
    m_lastBottom = bottom;
    const auto shape = Geometry::island(rect, top, bottom);
    const QRegion region(shape.toFillPolygon().toPolygon());
    if (region != mask())
        setMask(region);
}

bool Panel::event(QEvent *e)
{
    if (!rootObject()) return QQuickView::event(e);
    switch (e->type()) {
    case QEvent::Expose: {
        const bool handled = QQuickView::event(e);
        emit presentedChanged();
        return handled;
    }
    case QEvent::Enter:
        // KWin decides whether to focus a window before dispatching its first
        // click. Make it eligible on entry, without requesting activation.
        if (QGuiApplication::platformName() == "xcb") Platform::allowKeyboard(this);
        return QQuickView::event(e);
    case QEvent::MouseButtonPress:
        Platform::allowKeyboard(this);
        if (!isActive() && !QGuiApplication::platformName().startsWith("wayland"))
            requestActivate();
        return QQuickView::event(e);
    case QEvent::DragEnter:
    case QEvent::DragMove:
    case QEvent::Drop: {
        auto *drop = static_cast<QDropEvent*>(e);
        auto *data = drop->mimeData();
        if (drop->source() == this || files.busy() || (!data->hasImage() && !data->hasUrls()) ||
            !drop->possibleActions().testFlag(Qt::CopyAction)) {
            drop->ignore();
            return true;
        }
        const bool dual = profile.enabled("dual_drop") && !rootObject()->property("expanded").toBool()
                          && !data->urls().isEmpty();
        const bool share = dual && drop->position().x() < width()/2;
        bool accepted = true;
        if (e->type() == QEvent::Drop) {
            accepted = files.drop(data,share);
            rootObject()->setProperty("dropping",false);
        } else {
            rootObject()->setProperty("dual",dual);
            rootObject()->setProperty("sendZone",share);
            rootObject()->setProperty("dropping",true);
        }
        if (accepted) {
            drop->setDropAction(Qt::CopyAction);
            drop->accept();
        } else drop->ignore();
        return true;
    }
    case QEvent::DragLeave:
        rootObject()->setProperty("dropping",false);
        e->accept();
        return true;
    default:
        return QQuickView::event(e);
    }
}

bool Panel::startsAtLogin() const { return Platform::startsAtLogin(); }
bool Panel::legacyStartsAtLogin() const { return Platform::legacyStartsAtLogin(); }

bool Panel::setStartup(bool enabled)
{
    const bool previous = Platform::startsAtLogin();
    if (!Platform::setStartup(enabled)) return false;
    if (profile.setValue("launch_at_login",enabled)) return true;
    Platform::setStartup(previous);
    return false;
}

void Panel::quit()
{
    QCoreApplication::quit();
}

void Panel::openData()
{
    QDesktopServices::openUrl(QUrl::fromLocalFile(QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation)));
}

void Panel::showSettings()
{
    if (rootObject()) QMetaObject::invokeMethod(rootObject(),"settingsRequested");
}
