#pragma once
#include <QObject>
#include <QStringList>

class Panel;
class QWindow;
class Media;
class SystemState;

namespace Platform {
void start(Panel &panel, QObject *services);
void attachMedia(Media &media, QObject *parent);
void attachSystem(SystemState &state, QWindow *window, QObject *parent);
}
