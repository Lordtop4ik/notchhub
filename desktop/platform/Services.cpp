#include "Services.h"
#include "core/Panel.h"
#include <QDateTime>

void Platform::start(Panel &panel, QObject *services)
{
#if defined(Q_OS_LINUX) || defined(Q_OS_WIN)
    QObject::connect(&panel.systemState,&SystemState::resumed,&panel,[&panel] {
        panel.widgets.update(QDateTime::currentMSecsSinceEpoch());
        panel.media.refreshRequested();
        panel.place();
    });
    attachMedia(panel.media, services);
    attachSystem(panel.systemState, &panel, services);
#else
    Q_UNUSED(panel)
    Q_UNUSED(services)
#endif
}
