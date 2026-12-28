#include "Share.h"
#include <QWindow>
#ifdef HAVE_PURPOSE
#include <Purpose/AlternativesModel>
#include <Purpose/Menu>
#include <QJsonArray>
#include <QJsonObject>
#include <QMimeDatabase>
#include <QPointer>
#endif

void Platform::share(QWindow *window,const QList<QUrl> &files,std::function<void()> fallback)
{
    Q_UNUSED(window)
    Q_UNUSED(files)
#ifdef HAVE_PURPOSE
    static QPointer<Purpose::Menu> menu;
    if (!menu) menu = new Purpose::Menu();
    QJsonArray urls;
    for (const auto &url : files) urls.append(url.toString(QUrl::FullyEncoded));
    auto *model = menu->model();
    const auto type = QMimeDatabase().mimeTypeForUrl(files.first()).name();
    model->setInputData({{"urls",urls}, {"mimeType",type}});
    model->setPluginType("Export");
    menu->reload();
    if (model->rowCount() > 0) {
        menu->popup(QCursor::pos());
        return;
    }
#endif
    fallback();
}
