#pragma once
#include "storage/TrayStore.h"
#include "platform/Share.h"
#include <QUrl>

class QWindow;
class QMimeData;
class Tray final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList items READ items NOTIFY itemsChanged)
    Q_PROPERTY(QVariantList selected READ selected NOTIFY selectionChanged)
    Q_PROPERTY(int focusIndex READ focusIndex NOTIFY selectionChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY stateChanged)
    Q_PROPERTY(bool offer READ offer NOTIFY stateChanged)
    Q_PROPERTY(bool legacyAvailable READ legacyAvailable NOTIFY stateChanged)
    Q_PROPERTY(QString legacySize READ legacySize NOTIFY stateChanged)
    Q_PROPERTY(int missing READ missing NOTIFY stateChanged)
    Q_PROPERTY(QString error READ error NOTIFY stateChanged)
    Q_PROPERTY(bool sharing READ sharing NOTIFY stateChanged)
    Q_PROPERTY(QVariantMap previewInfo READ previewInfo NOTIFY previewChanged)
public:
    using ShareHandler = std::function<decltype(Platform::share)>;
    Tray(const Paths &paths, QWindow *window, ShareHandler handleShare = Platform::share);
    const QVariantList &items() const { return m_index.items; }
    QVariantList selected() const;
    int focusIndex() const { return m_focus; }
    bool busy() const { return m_busy; }
    bool legacyAvailable() const { return !m_index.migrated && !m_legacy.sources.isEmpty() && m_legacy.error.isEmpty(); }
    bool offer() const { return legacyAvailable() && !m_index.later; }
    int missing() const { return m_legacy.missing; }
    QString legacySize() const;
    QString error() const { return m_error; }
    bool sharing() const { return !m_fallback.isEmpty(); }
    bool drop(const QMimeData *data,bool share);
    Q_INVOKABLE void select(int index, int modifiers);
    Q_INVOKABLE void selectAll();
    Q_INVOKABLE void clearSelection();
    Q_INVOKABLE void step(int delta, bool extend);
    Q_INVOKABLE void removeSelected();
    Q_INVOKABLE void copySelected();
    Q_INVOKABLE void shareSelected();
    Q_INVOKABLE void confirmCopy(bool copy);
    Q_INVOKABLE void drag(int index);
    Q_INVOKABLE void migrate();
    Q_INVOKABLE void postpone();
    Q_INVOKABLE void prompt();
    Q_INVOKABLE void dismissError();
    Q_INVOKABLE void open(int index);
    Q_INVOKABLE QUrl thumbnail(int index) const;
    QVariantMap previewInfo() const { return m_preview; }
    Q_INVOKABLE void requestPreview(int index);
    Q_INVOKABLE void closePreview();
signals:
    void stateChanged();
    void itemsChanged();
    void selectionChanged();
    void added();
    void copied();
    void previewChanged();
private:
    void prepare(QStringList sources,QImage image,bool migration);
    bool commit(const TrayStore::Snapshot &index);
    void fail(const QString &reason);
    QList<QUrl> urls() const;
    void share(const QList<QUrl> &urls);
    void copy(const QList<QUrl> &urls);
    QWindow *m_window;
    ShareHandler m_handleShare;
    Paths m_paths;
    TrayStore::Snapshot m_index;
    TrayStore::Legacy m_legacy;
    QSet<int> m_selection;
    int m_anchor = -1, m_focus = -1;
    QString m_error;
    bool m_busy = false;
    QList<QUrl> m_fallback;
    QVariantMap m_preview;
    quint64 m_previewRequest = 0;
};
