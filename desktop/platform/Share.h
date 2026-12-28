#pragma once
#include <QUrl>
#include <functional>
class QWindow;
namespace Platform {
void share(QWindow *window,const QList<QUrl> &files,std::function<void()> fallback);
}
