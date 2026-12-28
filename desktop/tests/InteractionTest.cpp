#include "core/Widgets.h"
#include "storage/Profile.h"
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickStyle>
#include <QTemporaryDir>
#include <QtQuickTest/quicktest.h>

class Fixture : public QObject {
    Q_OBJECT
public slots:
    void applicationAvailable() { QQuickStyle::setStyle("Basic"); }
    void qmlEngineAvailable(QQmlEngine *engine)
    {
        if (!m_tmp.isValid()) qFatal("Unable to create the test profile");
        auto *profile = new Profile({m_tmp.path(),{},{}});
        profile->setParent(engine);
        auto *widgets = new Widgets(*profile);
        widgets->setParent(engine);
        engine->rootContext()->setContextProperty("profile", profile);
        engine->rootContext()->setContextProperty("widgets", widgets);
    }
private:
    QTemporaryDir m_tmp;
};
QUICK_TEST_MAIN_WITH_SETUP(Interaction, Fixture)
#include "InteractionTest.moc"
