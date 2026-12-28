#include "core/Downloads.h"
#include <QtTest>

class DownloadsTest : public QObject {
    Q_OBJECT
private slots:
    void finishAndCancel()
    {
        QTemporaryDir tmp;
        Downloads downloads;
        QSignalSpy complete(&downloads,&Downloads::completed);
        downloads.watch(tmp.path());
        QFile part(tmp.filePath("clip.mov.part"));
        QVERIFY(part.open(QFile::WriteOnly));
        part.write("demo");
        part.close();
        QTRY_COMPARE(downloads.status()["count"].toInt(),1);
        QVERIFY(part.remove());
        QTRY_VERIFY(downloads.status().isEmpty());
        QCOMPARE(complete.count(),0);
        QVERIFY(part.open(QFile::WriteOnly));
        part.write("test");
        part.close();
        QTRY_COMPARE(downloads.status()["count"].toInt(),1);
        QVERIFY(part.rename(tmp.filePath("clip.mov")));
        QTRY_COMPARE(complete.count(),1);
        QCOMPARE(downloads.status()["name"],"clip.mov");
        downloads.watch({});
        QVERIFY(downloads.status().isEmpty());
    }
};
QTEST_GUILESS_MAIN(DownloadsTest)
#include "DownloadsTest.moc"
