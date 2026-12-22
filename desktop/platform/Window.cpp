#include "Window.h"
#include "core/Geometry.h"
#include <QGuiApplication>
#include <QFontDatabase>
#include <QProcess>
#include <QScreen>
#include <QWindow>
#ifdef Q_OS_WIN
#include <windows.h>
#include <dcomp.h>

static bool canComposite()
{
    // A D3D device can exist without usable DirectComposition. In that case
    // Qt can render frames but never display the translucent top-level window.
    const auto library = LoadLibraryExW(L"dcomp.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!library) return false;
    const auto create = reinterpret_cast<decltype(&DCompositionCreateDevice2)>(
        GetProcAddress(library, "DCompositionCreateDevice2"));
    IDCompositionDevice2 *device = nullptr;
    const bool usable = create && SUCCEEDED(create(nullptr, IID_PPV_ARGS(&device))) && device;
    if (device) device->Release();
    FreeLibrary(library);
    return usable;
}
#endif
#ifdef HAVE_LAYER_SHELL
#include <LayerShellQt/Window>
#endif

#ifdef Q_OS_LINUX
static bool layerShell = false;
static bool gnomeAnchor()
{
    QProcess tool;
    auto env = QProcessEnvironment::systemEnvironment();
    env.insert("LC_ALL", "C");
    tool.setProcessEnvironment(env);
    tool.start("gnome-extensions", {"info", "notchhub-desktop@notchhub.local"});
    if (!tool.waitForFinished(1200)) {
        tool.kill();
        tool.waitForFinished(100);
        return false;
    }
    const auto out = tool.readAllStandardOutput();
    return out.contains("State: ACTIVE") || out.contains("State: ENABLED");
}
#endif

void Platform::selectBackend(int argc, char **argv)
{
#ifdef Q_OS_LINUX
    const auto desktop = qgetenv("XDG_CURRENT_DESKTOP").toLower();
    const bool wayland = !qEnvironmentVariableIsEmpty("WAYLAND_DISPLAY")
                         || qgetenv("XDG_SESSION_TYPE") == "wayland";
    QByteArray backend = qgetenv("QT_QPA_PLATFORM");
    for (int i = 1; i + 1 < argc; ++i)
        if (QByteArray(argv[i]) == "-platform" || QByteArray(argv[i]) == "--platform")
            backend = argv[i+1];
    if (!wayland || (!backend.isEmpty() && !backend.startsWith("wayland")))
        return;
#ifdef HAVE_LAYER_SHELL
    layerShell = desktop.contains("kde");
    // LayerShellQt::Window::get opts this window in. A process-wide shell
    // would also turn preferences and previews into anchored overlays.
    if (layerShell) return;
#endif
    if ((desktop.contains("gnome") || desktop.contains("ubuntu")) && gnomeAnchor())
        return;
    if (backend.isEmpty() && !qEnvironmentVariableIsEmpty("DISPLAY"))
        qputenv("QT_QPA_PLATFORM", "xcb;wayland");
#else
    Q_UNUSED(argc)
    Q_UNUSED(argv)
#ifdef Q_OS_WIN
    if (qEnvironmentVariableIsEmpty("QT_QUICK_BACKEND") &&
        qEnvironmentVariableIsEmpty("QSG_RHI_BACKEND") && !canComposite())
        qputenv("QT_QUICK_BACKEND", "software");
#endif
#endif
}

void Platform::prepare(QWindow *window)
{
#ifdef Q_OS_WIN
    // A minimal Windows environment can otherwise fall back to a serif font.
    auto font = QGuiApplication::font();
    for (const auto *name : {"Segoe UI Variable Text","Segoe UI","Inter","Arial","DejaVu Sans"}) {
        if (!QFontDatabase::hasFamily(name)) continue;
        font.setFamily(name);
        font.setStyleHint(QFont::SansSerif);
        QGuiApplication::setFont(font);
        break;
    }
#endif
    window->setTitle("NotchHub Desktop");
    window->setFlags(Qt::Tool | Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint |
                     Qt::NoDropShadowWindowHint);
    // Windows already shows Qt::Tool without activating. Changing its flags
    // on the first click can lose that click on a layered window.
    const auto backend = QGuiApplication::platformName();
    if (backend == "xcb" || backend.startsWith("wayland"))
        window->setFlag(Qt::WindowDoesNotAcceptFocus);
#ifdef HAVE_LAYER_SHELL
    if (layerShell && QGuiApplication::platformName().startsWith("wayland")) {
        using W = LayerShellQt::Window;
        auto *layer = W::get(window);
        layer->setScope("notchhub-desktop");
        layer->setAnchors(W::AnchorTop);
        layer->setLayer(W::LayerTop);
        layer->setExclusiveZone(0);
        layer->setCloseOnDismissed(false);
        layer->setKeyboardInteractivity(W::KeyboardInteractivityNone);
    }
#endif
}

void Platform::allowKeyboard(QWindow *window)
{
    if (!window->flags().testFlag(Qt::WindowDoesNotAcceptFocus)) return;
    window->setFlag(Qt::WindowDoesNotAcceptFocus,false);
#ifdef HAVE_LAYER_SHELL
    if (layerShell && QGuiApplication::platformName().startsWith("wayland")) {
        using W = LayerShellQt::Window;
        W::get(window)->setKeyboardInteractivity(W::KeyboardInteractivityOnDemand);
    }
#endif
}

void Platform::place(QWindow *window, int offset)
{
    auto *screen = QGuiApplication::primaryScreen();
    if (!screen)
        return;
    if (window->screen() != screen)
        window->setScreen(screen);
    const auto frame = Geometry::window(screen->availableGeometry(), offset);
    if (QGuiApplication::platformName().startsWith("wayland")) {
        window->resize(frame.size());
        window->setTitle(QString("NotchHub Desktop [%1]").arg(offset));
#ifdef HAVE_LAYER_SHELL
        if (layerShell)
            LayerShellQt::Window::get(window)->setMargins({0, offset, 0, 0});
#endif
    } else {
        window->setGeometry(frame);
    }
}
