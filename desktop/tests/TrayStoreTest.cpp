#include "storage/TrayStore.h"
#include "core/Tray.h"
#include <QtTest>

namespace {
QString fileAt(const QString &name)
{
    QDir().mkpath(QFileInfo(name).absolutePath());
    QFile file(name);
    if (!file.open(QFile::WriteOnly) || file.write("content") != 7) return {};
    return file.fileName();
}
}

class TrayStoreTest : public QObject {
    Q_OBJECT
private slots:
    void originalAndScreenshot()
    {
        QTemporaryDir tmp;
        Paths p{tmp.filePath("new"),{},{}};
        const auto original = fileAt(tmp.filePath("original.txt"));
        const auto temp = tmp.filePath("temp");
        const auto screenshot = fileAt(temp+"/image.png");
        auto batch = TrayStore::prepare(p,{original,screenshot},{},false,temp);
        QVERIFY2(batch.error.isEmpty(),qPrintable(batch.error));
        QCOMPARE(batch.items.size(),2);
        QCOMPARE(batch.items.first().toMap()["path"].toString(),original);
        auto copy = batch.items.last().toMap()["path"].toString();
        QVERIFY(copy != screenshot);
        QVERIFY(QFileInfo::exists(copy));
        QVERIFY(QFile::remove(screenshot));
        // Simulate exit between the copy and saving the index.
        auto index = TrayStore::load(p);
        QCOMPARE(index.items.size(),1);
        QCOMPARE(index.items.first().toMap()["path"].toString(),copy);
        index.items = batch.items;
        QVERIFY(TrayStore::save(p,index));
        index.dismissed.insert(index.items.last().toMap()["id"].toString());
        index.items.clear();
        QVERIFY(TrayStore::save(p,index));
        QVERIFY(TrayStore::load(p).items.isEmpty());
        QVERIFY(QFileInfo::exists(copy));
        QVERIFY(QFileInfo::exists(original));
        QVERIFY(!TrayStore::prepare(p,{screenshot},{},false,temp).error.isEmpty());
    }

    void legacyFolderAndSpace()
    {
        QTemporaryDir tmp;
        Paths p{tmp.filePath("new"),{},tmp.filePath("old")};
        auto folder = p.legacyData + "/tray_files/first/Folder";
        const auto old = fileAt(folder + "/.hidden/note");
        const auto manifest = p.legacyData + "/tray_index.json";
        QVERIFY(Json::save(manifest,QJsonDocument(QJsonArray{QJsonObject{{"path",folder}},
                                       QJsonObject{{"path",tmp.filePath("missing")}}})));
        auto inspection = TrayStore::inspect(p);
        QVERIFY(inspection.error.isEmpty());
        QCOMPARE(inspection.bytes,7);
        QCOMPARE(inspection.missing,1);
        auto initial = TrayStore::load(p);
        initial.later = true;
        QVERIFY(TrayStore::save(p,initial));
        QVERIFY(TrayStore::load(p).later);
        auto batch = TrayStore::prepare(p,inspection.sources,{},true,{},6);
        QCOMPARE(batch.error,"space");
        QVERIFY(!TrayStore::load(p).migrated);
        batch = TrayStore::prepare(p,inspection.sources,{},true,{});
        QVERIFY2(batch.error.isEmpty(),qPrintable(batch.error));
        auto migrated = TrayStore::load(p);
        QVERIFY(migrated.migrated);
        QCOMPARE(migrated.items.size(),1);
        const auto path = migrated.items.first().toMap()["path"].toString();
        QVERIFY(path != folder);
        QFile copy(path + "/.hidden/note");
        QVERIFY(copy.open(QFile::ReadOnly));
        QCOMPARE(copy.readAll(),"content");
        QVERIFY(QFileInfo::exists(old));
        QVERIFY(TrayStore::save(p,migrated));
        QCOMPARE(TrayStore::load(p).items.size(),1);
    }

    void deferredImportAfterIndexFailure()
    {
        QTemporaryDir tmp;
        Paths p{tmp.filePath("new"),{},tmp.filePath("legacy")};
        const auto old = fileAt(p.legacyData+"/tray_files/files/test.txt");
        const auto manifest = p.legacyData+"/tray_index.json";
        const QJsonObject entry{{"path",old}};
        QVERIFY(Json::save(manifest,QJsonDocument(QJsonArray{entry,entry})));
        {
            Tray initial(p,nullptr);
            QTRY_VERIFY(initial.offer());
            QVERIFY(!initial.legacySize().isEmpty());
            initial.postpone();
            QVERIFY(!initial.offer());
            QVERIFY(initial.items().isEmpty());
        }
        Tray tray(p,nullptr);
        QTRY_VERIFY(tray.legacyAvailable());
        QVERIFY(!tray.offer());
        tray.prompt();
        QVERIFY(tray.offer());

        // Force an atomic index write to fail after the copy was committed.
        const auto index = p.home+"/tray.json";
        QVERIFY(QFile::rename(index,index+".saved"));
        QVERIFY(QDir().mkpath(index));
        tray.migrate();
        QTRY_VERIFY(!tray.busy());
        QCOMPARE(tray.error(),"write");
        QCOMPARE(tray.items().size(),1);
        QVERIFY(!tray.legacyAvailable());
        tray.dismissError();
        tray.migrate();
        QVERIFY(!tray.busy());
        QVERIFY(QDir().rmdir(index));
        QVERIFY(QFile::rename(index+".saved",index));
        const auto recovered = TrayStore::load(p);
        QVERIFY(recovered.migrated);
        QCOMPARE(recovered.items,tray.items());
        QVERIFY(QFileInfo::exists(old));
        QCOMPARE(Json::read(manifest).array().size(),2);
    }

    void imageAndInvalidIndex()
    {
        QTemporaryDir tmp;
        Paths p{tmp.filePath("fresh"),{},tmp.filePath("old")};
        QImage photo(48,32,QImage::Format_RGB32);
        photo.fill(Qt::blue);
        auto batch = TrayStore::prepare(p,{},photo,false,{});
        QCOMPARE(batch.items.size(),1);
        QCOMPARE(QImage(batch.items.at(0).toMap()["path"].toString()).pixelColor(20,20),QColor(Qt::blue));
        const auto file = fileAt(p.home+"/tray.json");
        auto index = TrayStore::load(p);
        QVERIFY(!index.valid);
        QVERIFY(!TrayStore::save(p,index));
        QCOMPARE(QFileInfo(file).size(),7);
        const auto external = fileAt(tmp.filePath("external.txt"));
        QVERIFY(Json::save(p.legacyData+"/tray_index.json",QJsonDocument(QJsonArray{QJsonObject{{"path",external}}})));
        QCOMPARE(TrayStore::inspect(p).error,"unsafe");
        QCOMPARE(TrayStore::prepare(p,{external},{},true,{}).error,"unsafe");
    }
};
QTEST_GUILESS_MAIN(TrayStoreTest)
#include "TrayStoreTest.moc"
