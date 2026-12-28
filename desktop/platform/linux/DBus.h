#pragma once
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>

namespace Bus {
inline const QString properties = "org.freedesktop.DBus.Properties";

template <typename Result, typename Function>
void query(QObject *receiver, const QDBusConnection &bus, const QDBusMessage &request, Function done)
{
    auto *pending = new QDBusPendingCallWatcher(bus.asyncCall(request, 3000), receiver);
    QObject::connect(pending, &QDBusPendingCallWatcher::finished, receiver, [done](auto *watcher) {
        const QDBusPendingReply<Result> reply = *watcher;
        watcher->deleteLater();
        if (reply.isValid()) done(reply.value());
    });
}
}
