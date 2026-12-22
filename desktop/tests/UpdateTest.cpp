#include "core/Updater.h"
#include <QtTest>

class UpdateTest : public QObject {
    Q_OBJECT
private slots:
    void channelAndVerification()
    {
        const auto name = Release::asset("2.0.1");
        const auto href = "https://github.com/Lordtop4ik/notchhub/releases/download/desktop-v2.0.1/" + name;
        const auto digest = QCryptographicHash::hash("demo",QCryptographicHash::Sha256).toHex();
        QJsonObject asset{{"name",name},{"browser_download_url",href},{"size",4},
                          {"digest","sha256:"+QString::fromLatin1(digest)}};
        QJsonObject release{{"tag_name","desktop-v2.0.1"},{"assets",QJsonArray{asset}}};
        const auto installed = QVersionNumber(2,0,0);
        const auto next = Release::find({release},installed);
        QCOMPARE(next.version,"2.0.1");
        QVERIFY(Release::find({release},QVersionNumber(2,0,1)).name.isEmpty());
        QCOMPARE(Release::find({release},QVersionNumber(2,0,1),true).version, "2.0.1");
        QVERIFY(Release::find({release},QVersionNumber(2,0,2),true).name.isEmpty());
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
        QVERIFY(Release::find({release},installed).name.isEmpty());
        release["prerelease"] = false;
        asset["browser_download_url"] = "https://example.com/other.exe";
        release["assets"] = QJsonArray{asset};
        QVERIFY(Release::find({release},installed).name.isEmpty());
        asset["browser_download_url"] = href;
        asset["digest"] = "";
        release["assets"] = QJsonArray{asset};
        QVERIFY(Release::find({release},installed).name.isEmpty());
    }
};
QTEST_GUILESS_MAIN(UpdateTest)
#include "UpdateTest.moc"
