#include "Downloads.h"
#include <QDesktopServices>
#include <QDateTime>
#include <QDir>
#include <QLocale>
#include <QFutureWatcher>
#include <QUrl>
#include <QtConcurrent/QtConcurrentRun>

Downloads::Downloads()
{
    m_rescan.setSingleShot(true);
    m_clear.setSingleShot(true);
    connect(&m_rescan,&QTimer::timeout,this,&Downloads::scan);
    connect(&m_clear,&QTimer::timeout,this,[this] { m_status.clear(); emit changed(); });
    auto dirty = [this] {
        if (!m_rescan.isActive()) m_rescan.start(150);
    };
    connect(&m_files,&QFileSystemWatcher::directoryChanged,this,dirty);
    connect(&m_files,&QFileSystemWatcher::fileChanged,this,dirty);
}

void Downloads::watch(const QString &folder)
{
    if (folder == m_folder) return;
    ++m_serial;
    m_folder = folder;
    m_rescan.stop();
    m_clear.stop();
    const auto paths = m_files.files() + m_files.directories();
    if (!paths.isEmpty()) m_files.removePaths(paths);
    m_prior.clear();
    m_sample.invalidate();
    m_status.clear();
    emit changed();
    if (!folder.isEmpty() && m_files.addPath(folder)) m_rescan.start(150);
}

void Downloads::scan()
{
    struct Sample { QMap<QString,Partial> partials; QString completed; };
    auto *watcher = new QFutureWatcher<Sample>(this);
    connect(watcher,&QFutureWatcherBase::finished,this,[this,watcher,serial=++m_serial] {
        watcher->deleteLater();
        if (serial != m_serial) return;
        const auto sample = watcher->result();
        auto watched = m_files.files();
        qint64 bytes = 0, delta = 0;
        int count = 0;
        QString name;
        const auto now = QDateTime::currentMSecsSinceEpoch();
        for (auto it=sample.partials.begin(); it!=sample.partials.end(); ++it) {
            // Only sleeping transfers need a separate wake-up on resumption.
            // While downloading we already sample the directory once a second.
            if (now - it->modified > 60000) {
                if (!watched.removeOne(it.key())) m_files.addPath(it.key());
                continue;
            }
            if (m_prior.contains(it.key())) delta += qMax(qint64(0),it->size-m_prior[it.key()].size);
            bytes += it->size;
            ++count;
            name = QFileInfo(it->finalPath).fileName();
        }
        if (!watched.isEmpty()) m_files.removePaths(watched);
        const auto elapsed = m_sample.isValid() ? qMax<qint64>(1,m_sample.elapsed()) : 1000;
        m_sample.start();
        m_prior = sample.partials;
        if (count) {
            m_clear.stop();
            m_status = {{"name",name},{"count",count},{"size",QLocale().formattedDataSize(bytes)},
                        {"speed",QLocale().formattedDataSize(delta*1000/elapsed)},{"done",false}};
            m_rescan.start(1000);
        } else if (!sample.completed.isEmpty()) {
            m_status = {{"done",true},{"name",sample.completed},{"count",0}};
            m_clear.start(3000);
            emit completed();
        } else if (!m_clear.isActive()) {
            m_status.clear();
        }
        emit changed();
    });
    watcher->setFuture(QtConcurrent::run([dir=m_folder,before=m_prior] {
        Sample sample;
        const auto files = QDir(dir).entryInfoList({"*.part","*.crdownload","*.download","*.partial"},
                                                   QDir::Files|QDir::NoSymLinks|QDir::Hidden,QDir::Unsorted);
        for (const auto &info : files) {
            auto full = info.absoluteFilePath();
            auto final = full.chopped(info.suffix().size()+1);
            const bool existing = before.contains(full) ? before.value(full).existing : QFileInfo::exists(final);
            sample.partials.insert(full,{info.size(),info.lastModified().toMSecsSinceEpoch(),existing,final});
        }
        for (auto it=before.begin(); it!=before.end(); ++it) {
            if (sample.partials.contains(it.key()) || it->existing || QFileInfo::exists(it.key())) continue;
            const QFileInfo finished(it->finalPath);
            if (finished.isFile() && finished.size() >= it->size)
                sample.completed = finished.fileName();
        }
        return sample;
    }));
}

void Downloads::reveal()
{
    if (!m_folder.isEmpty()) QDesktopServices::openUrl(QUrl::fromLocalFile(m_folder));
}
