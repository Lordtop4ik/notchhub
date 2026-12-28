#include "platform/Window.h"
#include <QAbstractNativeEventFilter>
#include <QDrag>
#include <QGuiApplication>
#include <QMimeData>
#include <QPointer>
#include <QTimer>
#include <xcb/xcb.h>

namespace {
// GTK 4 can request XdndSelection from a helper window with CurrentTime.
// Qt's XCB backend then cannot match the request to its drop transaction.
class FileDrop final : public QObject, public QAbstractNativeEventFilter {
public:
    FileDrop(QDrag *drag, xcb_connection_t *connection)
        : QObject(drag), connection(connection), mime(drag->mimeData())
    {
        waitForStatus.setSingleShot(true);
        connect(&waitForStatus, &QTimer::timeout, this, [this] { notify(early, false); });
        qGuiApp->installNativeEventFilter(this);
    }

    void finish(Qt::DropAction action)
    {
        completed = true;
        if (waitForStatus.isActive()) {
            waitForStatus.stop();
            notify(early, false);
        }
        if (action != Qt::CopyAction) qGuiApp->removeNativeEventFilter(this);
    }

private:
    xcb_atom_t atom(const char *name) const
    {
        const auto cookie = xcb_intern_atom(connection, false, qstrlen(name), name);
        auto *reply = xcb_intern_atom_reply(connection, cookie, nullptr);
        const xcb_atom_t value = reply ? reply->atom : XCB_NONE;
        free(reply);
        return value;
    }

    bool nativeEventFilter(const QByteArray &type, void *message, qintptr *) override
    {
        if (type != "xcb_generic_event_t") return false;
        const int event = static_cast<xcb_generic_event_t *>(message)->response_type & 0x7f;
        if (event == XCB_CLIENT_MESSAGE) {
            const auto &msg = *static_cast<xcb_client_message_event_t *>(message);
            if (msg.format == 32 && msg.type == status && !completed) {
                owner = msg.window;
                // Nautilus reads the URI list on hover to decide whether to
                // accept the drop, before the status acceptance bit is set.
                target = msg.data.data32[0];
                if (waitForStatus.isActive() && matches(early)) {
                    waitForStatus.stop();
                    sendFiles(early);
                }
            }
            if (msg.type == finished && msg.window == owner && msg.data.data32[0] == target)
                target = XCB_NONE;
        }
        if (event != XCB_SELECTION_REQUEST) return false;
        const auto &request = *static_cast<xcb_selection_request_event_t *>(message);
        if (request.selection != selection || !request.property) return false;

        if (request.target == targets) {
            // Mutter asks for TARGETS as soon as XWayland owns the selection,
            // before a destination is known. Advertise formats only, no paths.
            if (!completed) {
                proxy = request.requestor;
                proxyTime = request.time;
            }
            const xcb_atom_t formats[] = {targets, uris};
            xcb_change_property(connection, XCB_PROP_MODE_REPLACE, request.requestor,
                                request.property, XCB_ATOM_ATOM, 32, 2, formats);
            notify(request, true);
            return true;
        }
        if (request.target != uris || request.requestor == target) return false;
        // Mutter reuses the initial TARGETS timestamp on another window
        // of the same X client. GTK uses CurrentTime instead.
        if (request.time != XCB_CURRENT_TIME
            && (request.time != proxyTime || !sameClient(proxy, request.requestor)))
            return false;
        if (matches(request)) {
            sendFiles(request);
        } else if (!completed && !waitForStatus.isActive()) {
            // GTK preload may arrive just before the first XdndStatus.
            // Wait for that client to identify itself before sending paths.
            early = request;
            waitForStatus.start(250);
        } else {
            return false;
        }
        return true;
    }

    bool matches(const xcb_selection_request_event_t &request) const
    {
        return target && request.owner == owner && sameClient(target, request.requestor);
    }

    void sendFiles(const xcb_selection_request_event_t &request)
    {
        const auto data = mime->data("text/uri-list");
        if (!data.isEmpty())
            xcb_change_property(connection, XCB_PROP_MODE_REPLACE, request.requestor,
                                request.property, uris, 8, data.size(), data.constData());
        notify(request, !data.isEmpty());
    }

    void notify(const xcb_selection_request_event_t &request, bool success)
    {
        // SendEvent reads a full 32-byte wire event, including padding.
        struct Reply : xcb_selection_notify_event_t { char pad[32 - sizeof(xcb_selection_notify_event_t)]; };
        Reply reply{};
        reply.response_type = XCB_SELECTION_NOTIFY;
        reply.requestor = request.requestor;
        reply.selection = selection;
        reply.target = request.target;
        reply.property = success ? request.property : XCB_NONE;
        reply.time = request.time;
        xcb_send_event(connection, false, request.requestor, XCB_EVENT_MASK_NO_EVENT,
                       reinterpret_cast<const char *>(&reply));
        xcb_flush(connection);
    }

    bool sameClient(xcb_window_t a, xcb_window_t b) const
    {
        return ((a ^ b) & ~xcb_get_setup(connection)->resource_id_mask) == 0;
    }

    xcb_connection_t *connection;
    const QMimeData *mime;
    const xcb_atom_t targets = atom("TARGETS");
    const xcb_atom_t status = atom("XdndStatus"), finished = atom("XdndFinished");
    const xcb_atom_t selection = atom("XdndSelection"), uris = atom("text/uri-list");
    QTimer waitForStatus;
    xcb_selection_request_event_t early{};
    bool completed = false;
    xcb_timestamp_t proxyTime = XCB_CURRENT_TIME;
    xcb_window_t proxy = XCB_NONE;
    xcb_window_t owner = XCB_NONE, target = XCB_NONE;
};
}

void Platform::dragFiles(QDrag *drag)
{
    // Qt retains the QDrag until XdndFinished or timeout. Never serve a
    // previous drop if another drag begins before that timeout.
    static QPointer<FileDrop> pending;
    if (pending) qGuiApp->removeNativeEventFilter(pending);
    auto *x11 = qGuiApp->nativeInterface<QNativeInterface::QX11Application>();
    if (x11) pending = new FileDrop(drag, x11->connection());
    const auto action = drag->exec(Qt::CopyAction);
    if (pending) pending->finish(action);
}
