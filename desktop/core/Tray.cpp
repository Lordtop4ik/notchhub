#include "Tray.h"
#include "platform/Window.h"
#include <QClipboard>
#include <QDesktopServices>
#include <QDir>
#include <QDrag>
#include <QFileIconProvider>
#include <QFutureWatcher>
#include <QGuiApplication>
#include <QMimeData>
#include <QPointer>
#include <QLocale>
#include <QMimeDatabase>
#include <QWindow>
#include <QtConcurrent/QtConcurrentRun>

Tray::Tray(const Paths &paths,QWindow *window,ShareHandler handleShare)
    : m_window(window), m_handleShare(std::move(handleShare)), m_paths(paths), m_index(TrayStore::load(paths))
{
    if (!m_index.valid) { m_error = "index"; return; }
    if (!paths.legacyData.isEmpty() && !m_index.migrated) {
        auto *watcher = new QFutureWatcher<TrayStore::Legacy>(this);
        connect(watcher,&QFutureWatcherBase::finished,this,[this,watcher] {
            m_legacy = watcher->result();
            watcher->deleteLater();
            if (!m_legacy.error.isEmpty()) m_error = m_legacy.error;
            emit stateChanged();
        });
        watcher->setFuture(QtConcurrent::run([paths] { return TrayStore::inspect(paths); }));
    }
}

QString Tray::legacySize() const
{
    return QLocale().formattedDataSize(m_legacy.bytes);
}

void Tray::fail(const QString &reason)
{
    m_error = reason;
    emit stateChanged();
}

void Tray::dismissError() { fail({}); }

bool Tray::commit(const TrayStore::Snapshot &index)
{
    if (!TrayStore::save(m_paths,index)) {
        fail("write");
        return false;
    }
    m_index = index;
    return true;
}

void Tray::prepare(QStringList sources, QImage image, bool migration)
{
    if (m_busy || !m_index.valid) return;
    m_busy = true;
    m_error.clear();
    emit stateChanged();
    auto *watcher = new QFutureWatcher<TrayStore::Batch>(this);
    connect(watcher,&QFutureWatcherBase::finished,this,[this,watcher] {
        auto batch = watcher->result();
        watcher->deleteLater();
        m_busy = false;
        if (!batch.error.isEmpty()) {
            fail(batch.error);
            return;
        }
        auto next = m_index;
        for (const auto &entry : std::as_const(batch.items)) {
            const auto path = entry.toMap().value("path");
            next.items.removeIf([path](const QVariant &v) { return v.toMap().value("path") == path; });
            next.items.append(entry);
        }
        next.migrated |= batch.migration;
        const bool saved = commit(next);
        if (!saved && batch.migration) {
            // The entire copy already has a committed recovery manifest. Mark
            // it as imported in memory as well, even if the index disk is full.
            m_index = next;
        }
        if (saved || batch.migration) {
            clearSelection();
            emit itemsChanged();
            emit added();
        }
        emit stateChanged();
    });
    watcher->setFuture(QtConcurrent::run([paths=m_paths,sources,image,migration] {
        return TrayStore::prepare(paths,sources,image,migration,QDir::tempPath());
    }));
}

bool Tray::drop(const QMimeData *data, bool send)
{
    if (m_busy || !data) return false;
    QStringList sources;
    QList<QUrl> files;
    for (const auto &url : data->urls()) {
        if (!url.isLocalFile() || !url.host().isEmpty()) return false;
        files.append(url);
        sources.append(url.toLocalFile());
    }
    if (send) {
        if (files.isEmpty()) return false;
        share(files);
        return true;
    }
    if (!m_index.valid) return false;
    QImage image;
    if (sources.isEmpty() && data->hasImage())
        image = qvariant_cast<QImage>(data->imageData());
    if (sources.isEmpty() && image.isNull()) return false;
    prepare(sources,image,false);
    return true;
}

void Tray::migrate()
{
    if (legacyAvailable() && !m_busy) prepare(m_legacy.sources,{},true);
}

void Tray::postpone()
{
    auto next = m_index;
    next.later = true;
    if (commit(next)) emit stateChanged();
}

void Tray::prompt()
{
    m_index.later = false;
    emit stateChanged();
}

QVariantList Tray::selected() const
{
    QVariantList result;
    for (int i = 0; i < items().size(); ++i)
        if (m_selection.contains(i)) result.append(i);
    return result;
}

void Tray::select(int index, int modifiers)
{
    if (index < 0 || index >= items().size()) return;
    const bool multiple = modifiers & Qt::ControlModifier;
    if (modifiers & Qt::ShiftModifier && m_anchor >= 0) {
        if (!multiple) m_selection.clear();
        for (int i = qMin(index,m_anchor); i <= qMax(index,m_anchor); ++i) m_selection.insert(i);
    } else {
        if (!multiple) m_selection.clear();
        if (multiple && m_selection.contains(index)) m_selection.remove(index);
        else m_selection.insert(index);
        m_anchor = index;
    }
    m_focus = index;
    emit selectionChanged();
}

void Tray::selectAll()
{
    for (int i = 0; i < items().size(); ++i) m_selection.insert(i);
    m_focus = int(items().size()) - 1;
    m_anchor = 0;
    emit selectionChanged();
}

void Tray::clearSelection()
{
    m_selection.clear();
    m_anchor = m_focus = -1;
    emit selectionChanged();
}

void Tray::step(int delta, bool extend)
{
    if (items().isEmpty()) return;
    const int last = int(items().size())-1;
    const int next = m_focus < 0 ? (delta > 0 ? 0 : last) : qBound(0,m_focus+delta,last);
    select(next, extend ? Qt::ShiftModifier : Qt::NoModifier);
}

void Tray::removeSelected()
{
    if (m_selection.isEmpty()) return;
    auto next = m_index;
    for (int i = int(next.items.size())-1; i >= 0; --i) {
        if (!m_selection.contains(i)) continue;
        auto entry = next.items.takeAt(i).toMap();
        if (entry["owned"].toBool()) next.dismissed.insert(entry["id"].toString());
    }
    if (commit(next)) {
        clearSelection();
        emit itemsChanged();
    }
}

QList<QUrl> Tray::urls() const
{
    QList<QUrl> files;
    for (const auto &index : selected()) {
        const auto path = items().at(index.toInt()).toMap()["path"].toString();
        if (QFileInfo::exists(path)) files.append(QUrl::fromLocalFile(path));
    }
    return files;
}

void Tray::copy(const QList<QUrl> &files)
{
    if (files.isEmpty()) { fail("missing"); return; }
    auto *data = new QMimeData;
    data->setUrls(files);
    QGuiApplication::clipboard()->setMimeData(data);
    emit copied();
}

void Tray::copySelected() { copy(urls()); }

void Tray::share(const QList<QUrl> &files)
{
    if (files.isEmpty()) { fail("missing"); return; }
    m_handleShare(m_window, files, [guard=QPointer<Tray>(this),files] {
        if (!guard) return;
        guard->m_fallback = files;
        emit guard->stateChanged();
    });
}

void Tray::shareSelected() { share(urls()); }

void Tray::confirmCopy(bool accepted)
{
    const auto files = std::exchange(m_fallback,{});
    if (accepted) copy(files);
    emit stateChanged();
}

void Tray::drag(int index)
{
    if (!m_selection.contains(index)) select(index,0);
    const auto files = urls();
    if (files.isEmpty()) { fail("missing"); return; }
    auto *drag = new QDrag(m_window);
    auto *data = new QMimeData;
    data->setUrls(files);
    drag->setMimeData(data);
    drag->setPixmap(QFileIconProvider().icon(QFileInfo(files.front().toLocalFile())).pixmap(40,40));
    // Qt owns the drag. X11 peers can request the URI list after exec()
    // returns and release it only once the target sends XdndFinished.
#ifdef Q_OS_LINUX
    Platform::dragFiles(drag);
#else
    drag->exec(Qt::CopyAction);
#endif
}

void Tray::open(int index)
{
    if (index < 0 || index >= items().size()) return;
    const auto path = items().at(index).toMap()["path"].toString();
    if (!QFileInfo::exists(path) || !QDesktopServices::openUrl(QUrl::fromLocalFile(path)))
        fail("missing");
}

static QVariantMap readPreview(QVariantMap entry)
{
    const auto path = entry["path"].toString();
    const QFileInfo file(path);
    entry["missing"] = !file.exists();
    entry["size"] = QLocale().formattedDataSize(file.size());
    entry["url"] = QUrl::fromLocalFile(path);
    if (!file.isFile()) return entry;
    const auto mime = QMimeDatabase().mimeTypeForFile(file,QMimeDatabase::MatchExtension);
    entry["image"] = mime.name().startsWith("image/");
    if (mime.inherits("text/plain")) {
        QFile text(path);
        if (text.open(QIODevice::ReadOnly)) entry["content"] = QString::fromUtf8(text.read(65536));
    }
    return entry;
}

QUrl Tray::thumbnail(int index) const
{
    if (index < 0 || index >= items().size()) return {};
    const auto item = items().at(index).toMap();
    if (item.value("folder").toBool()) return {};
    const auto path = item.value("path").toString();
    static const QSet<QString> formats{"png","jpg","jpeg","bmp","webp","gif"};
    if (!formats.contains(QFileInfo(path).suffix().toLower())) return {};
    const auto url = QUrl::fromLocalFile(path);
    return url.host().isEmpty() ? url : QUrl{};
}

void Tray::requestPreview(int index)
{
    if (index < 0 || index >= items().size()) return;
    const auto item = items().at(index).toMap();
    const auto request = ++m_previewRequest;
    m_preview = {{"name",item["name"]},{"loading",true}};
    emit previewChanged();
    auto *watcher = new QFutureWatcher<QVariantMap>(this);
    connect(watcher,&QFutureWatcherBase::finished,this,[this,watcher,request] {
        watcher->deleteLater();
        if (request != m_previewRequest) return;
        m_preview = watcher->result();
        emit previewChanged();
    });
    watcher->setFuture(QtConcurrent::run(readPreview,item));
}

void Tray::closePreview()
{
    ++m_previewRequest;
    m_preview.clear();
    emit previewChanged();
}
