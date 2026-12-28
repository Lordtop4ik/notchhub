#include "core/Updater.h"
#include <QtTest>

class UpdateTest : public QObject {
    Q_OBJECT
private slots:
    void previewChannels()
    {
        using Package = Release::Package;
        auto release = [](QString version) {
            const QString tag = "desktop-v" + version;
            QJsonArray assets;
            for (const auto &suffix : {"-x64.exe","-x86_64.AppImage"}) {
                const auto name = "NotchHub-Desktop-" + version + suffix;
                const auto href = "https://github.com/Lordtop4ik/notchhub/releases/download/" + tag + "/" + name;
                assets.append(QJsonObject{{"name",name},{"browser_download_url",href},{"size",42},
                                          {"digest","sha256:"+QString(64,'a')}});
            }
            return QJsonObject{{"tag_name",tag},{"prerelease",version.contains("-preview")},{"assets",assets}};
        };
        auto draft = release("2.1.0-preview1");
        draft["draft"] = true;
        const QJsonArray list{release("2.0.0-preview9"),release("2.0.0-preview10"), draft,
                              release("2.0.0-preview11-extra"),release("2.0.0-preview2")};
        for (auto package : {Package::AppImage,Package::Windows}) {
            const auto update = Release::find(list,"2.0.0-preview3",package);
            QCOMPARE(update.version,"2.0.0-preview10");
            QVERIFY(update.name.endsWith(package == Package::Windows ? "-x64.exe" : "-x86_64.AppImage"));
            QVERIFY(Release::find(list,"2.0.0-preview10",package).name.isEmpty());
            QVERIFY(Release::find(list,"1.9.9",package).name.isEmpty());
            auto final = list;
            final.append(release("2.0.0"));
            QCOMPARE(Release::find(final,"2.0.0-preview10",package).version,"2.0.0");
            QVERIFY(Release::find(final,"2.0.0",package).name.isEmpty());
            final.append(release("2.0.1-preview1"));
            QCOMPARE(Release::find(final,"2.0.0-preview3",package).version,"2.0.1-preview1");
        }
        QVERIFY(Release::find(list,"2.0.0-preview3",Package::Deb).name.isEmpty());
    }

#ifdef Q_OS_LINUX
    void atomicAppImage()
    {
        QTemporaryDir tmp;
        QVERIFY(tmp.isValid());
        const auto image = tmp.filePath("My Notch #1.AppImage");
        const auto cache = tmp.filePath("download");
        const auto header = QByteArray::fromHex("7f454c460201010041490200");
        const auto old = header+"original";
        const auto next = header+QByteArray(1200000,'a');
        QFile original(image), download(cache);
        QVERIFY(original.open(QFile::WriteOnly));
        QCOMPARE(original.write(old),old.size());
        original.close();
        QVERIFY(original.setPermissions(QFile::ReadOwner|QFile::WriteOwner|QFile::ExeOwner));
        QVERIFY(original.open(QFile::ReadOnly));
        QVERIFY(download.open(QFile::WriteOnly));
        QCOMPARE(download.write(next),next.size());
        download.close();
        Release release;
        release.size = next.size();
        release.sha256 = QByteArray(32,'b');
        QVERIFY(!release.replaceAppImage(cache,image));
        QFile before(image);
        QVERIFY(before.open(QFile::ReadOnly));
        QCOMPARE(before.readAll(),old);
        release.sha256 = QCryptographicHash::hash(next,QCryptographicHash::Sha256);
        QVERIFY(QFile::link(image,tmp.filePath("link")));
        QVERIFY(!release.replaceAppImage(cache,tmp.filePath("link")));
        QVERIFY(release.replaceAppImage(cache,image));
        QCOMPARE(original.readAll(),old);
        QFile after(image);
        QVERIFY(after.open(QFile::ReadOnly));
        QCOMPARE(after.readAll(),next);
        QVERIFY(QFileInfo(image).isExecutable());
    }
#endif

    void channelAndVerification()
    {
        const auto package = Release::package();
        const auto name = Release::asset("2.0.1",package);
        const auto href = "https://github.com/Lordtop4ik/notchhub/releases/download/desktop-v2.0.1/" + name;
        const auto digest = QCryptographicHash::hash("demo",QCryptographicHash::Sha256).toHex();
        QJsonObject asset{{"name",name},{"browser_download_url",href},{"size",4},
                          {"digest","sha256:"+QString::fromLatin1(digest)}};
        QJsonObject release{{"tag_name","desktop-v2.0.1"},{"assets",QJsonArray{asset}}};
        const QString installed = "2.0.0";
        const auto next = Release::find({release},installed,package);
        QCOMPARE(next.version,"2.0.1");
        QVERIFY(Release::find({release},"2.0.1",package).name.isEmpty());
        QCOMPARE(Release::find({release},"2.0.1-preview2",package).version, "2.0.1");
        QVERIFY(Release::find({release},"2.0.2-preview1",package).name.isEmpty());
        QTemporaryDir tmp;
        QFile file(tmp.filePath("package"));
        QVERIFY(file.open(QFile::WriteOnly));
        file.write("demo");
        file.close();
        QVERIFY(next.verify(file.fileName()));
        QVERIFY(file.open(QFile::WriteOnly));
        file.write("edit");
        file.close();
        QVERIFY(!next.verify(file.fileName()));
        release["prerelease"] = true;
        QVERIFY(Release::find({release},installed,package).name.isEmpty());
        release["prerelease"] = false;
        asset["browser_download_url"] = "https://example.com/other.exe";
        release["assets"] = QJsonArray{asset};
        QVERIFY(Release::find({release},installed,package).name.isEmpty());
        asset["browser_download_url"] = href;
        asset["digest"] = "";
        release["assets"] = QJsonArray{asset};
        QVERIFY(Release::find({release},installed,package).name.isEmpty());
    }
};
QTEST_GUILESS_MAIN(UpdateTest)
#include "UpdateTest.moc"
