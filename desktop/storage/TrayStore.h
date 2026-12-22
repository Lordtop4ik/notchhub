#pragma once
#include "Profile.h"
#include <QImage>

namespace TrayStore {
struct Legacy {
    QStringList sources;
    qint64 bytes = 0;
    int missing = 0;
    QString error;
};
struct Batch {
    QVariantList items;
    bool migration = false;
    QString error;
};
struct Snapshot {
    QVariantList items;
    QSet<QString> dismissed;
    bool migrated = false;
    bool later = false;
    bool valid = true;
};

Legacy inspect(const Paths &paths);
Snapshot load(const Paths &paths);
bool save(const Paths &paths, const Snapshot &snapshot);
Batch prepare(const Paths &paths, const QStringList &sources, const QImage &image, bool migration,
              const QString &temporary, qint64 limit = -1);
}
