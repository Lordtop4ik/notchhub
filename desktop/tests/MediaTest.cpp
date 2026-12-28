#include "core/Media.h"
#include "core/Artwork.h"
#include <QPainter>
#include <QtTest>

class MediaTest : public QObject {
    Q_OBJECT
private slots:
    void sessionOwnership()
    {
        Artwork art;
        Media media(&art);
        QSignalSpy commands(&media, &Media::command);
        QSignalSpy changes(&media, &Media::trackChanged);
        Track a{"music","/track/a","Same","Album"};
        a.playing = true;
        a.durationMs = 90000;
        a.canSeek = true;
        Track b{"browser","/track/b","Same","Album"};
        media.update(a);
        media.update(b);
        QCOMPARE(media.track()["owner"],"music");
        media.control("seek",0.5);
        QCOMPARE(commands.takeFirst(), QVariantList({"music","/track/a","seek",45000LL}));
        b.playing = true;
        media.update(b);
        media.update(a);
        QCOMPARE(media.track()["owner"],"browser");
        media.control("seek",1);
        QVERIFY(commands.isEmpty());
        media.control("previous");
        QCOMPARE(commands.takeFirst().first(),"browser");
        b.id = "/track/c";
        media.update(b);
        QVERIFY(changes.last().first().toBool());
        media.remove("browser");
        QCOMPARE(media.track()["owner"],"music");
        media.control("toggle");
        QCOMPARE(commands.takeFirst().first(),"music");
        media.remove("music");
        QVERIFY(!media.live());
        media.control("next");
        QVERIFY(commands.isEmpty());
    }

    void glowSamplesTheVisibleEdge()
    {
        Artwork art;
        QImage cover(200,100,QImage::Format_RGB32);
        cover.fill(Qt::blue);
        QPainter paint(&cover);
        paint.fillRect(50,0,100,100,Qt::red);
        paint.fillRect(78,28,44,44,Qt::green);
        paint.end();
        const auto key = art.add(cover).section('/',-1);
        QSize size;
        for (auto style : {"classic","vinyl"}) {
            const auto glow = art.requestImage(key+"/glow/"+style,&size,{});
            QCOMPARE(size,glow.size());
            const auto edge = glow.pixelColor(52,16);
            QVERIFY(edge.alpha() > 0);
            QVERIFY(edge.red() > 240 && !edge.green() && !edge.blue());
            QCOMPARE(glow.pixelColor(52,52).alpha(),0);
        }
    }

    void lateArtwork()
    {
        Artwork art;
        Media media(&art);
        Track t{"session","1","Track"};
        QImage cover(24,24,QImage::Format_RGB32);
        cover.fill(Qt::red);
        QBuffer bytes;
        bytes.open(QIODevice::WriteOnly);
        QVERIFY(cover.save(&bytes,"PNG"));
        t.image = bytes.data();
        media.update(t);
        t.id = "2";
        t.image.clear();
        media.update(t);
        QThreadPool::globalInstance()->waitForDone();
        QCoreApplication::processEvents();
        QVERIFY(media.cover().isEmpty());
        t.image = bytes.data();
        media.update(t);
        QTRY_VERIFY(!media.cover().isEmpty());
    }
};
QTEST_GUILESS_MAIN(MediaTest)
#include "MediaTest.moc"
