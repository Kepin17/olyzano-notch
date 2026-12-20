#include "app/NotchController.h"
#include "app/NearbyController.h"
#include "app/CloudController.h"
#include "audio/AudioController.h"
#include "audio/Hardware.h"
#include "app/DocSummaryController.h"
#include "app/KnowledgeController.h"
#include "app/TaskSuggestController.h"
#include "app/AssistantChat.h"
#include "app/TranslateController.h"
#include "app/MattingController.h"
#include "app/RecordController.h"
#include "app/FormController.h"
#include "app/VisionController.h"
#include "platform/AndroidMirror.h"
#include "app/LanguageController.h"
#include "app/ShareController.h"
#include "services/QrImage.h"
#include "services/GuiImageProvider.h"
#include "platform/DesktopIntegration.h"
#include "platform/Activities.h"
#include "platform/AppDock.h"
#include "platform/Wellbeing.h"
#include "platform/AudioLevels.h"
#include "platform/ColorPicker.h"
#include "platform/DesktopNotifications.h"
#include "platform/Sounds.h"
#include "platform/KdeConnect.h"
#include "platform/Theme.h"
#include "platform/GamingMode.h"
#include "platform/AppMenu.h"
#include "platform/Doomscroll.h"
#include "platform/Prayer.h"
#include "platform/Tasks.h"
#include "platform/ApiTester.h"
#include "platform/SshManager.h"
#include "platform/DatabaseManager.h"
#include "platform/CodingAgent.h"
#include "platform/Assistant.h"
#include "platform/AssistantCorpus.h"
#include "platform/Updates.h"
#include "platform/Launcher.h"
#include "platform/TrayHost.h"
#include "platform/Karaoke.h"
#include "platform/PanelBar.h"
#include "platform/QuickSettings.h"
#include "platform/SystemStats.h"
#include "platform/ClipboardHistory.h"
#include "platform/MemoryTuner.h"
#include "platform/MonitorModel.h"
#include "platform/Monitors.h"
#include "services/CoverCache.h"
#include "platform/PhotoBooth.h"
#ifdef Q_OS_WIN
#include "platform/SearchHotkey_win.h"
#endif
#include "platform/Lyrics.h"
#include "platform/MediaPlayers.h"
#include "platform/SystemEvents.h"

#ifdef Q_OS_WIN
#include "platform/WinAudioSessions.h"
#endif

#include <QDir>
#include <QFileInfo>
#include <QTimer>
#include <QJSValue>
#include <functional>
#include <memory>
#include <QApplication>
#ifdef Q_OS_WIN
#include <QMenu>
#include <QSystemTrayIcon>
#endif
#include <QFile>
#include <QIcon>
#include <QImageReader>
#include <QLockFile>
#include <QQmlApplicationEngine>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQuickImageProvider>
#include <QQuickItem>
#include <QWheelEvent>
#include <QQuickWindow>
#include <QScreen>
#include <QSocketNotifier>
#include <QStandardPaths>

#ifdef Q_OS_UNIX
#include <csignal>
#include <sys/socket.h>
#include <unistd.h>
#endif

// image://tray/<item key>/<revision> -> the icon of a tray item. The icon theme is only used on the GUI thread (GuiImageProvider.h).
static QQmlImageProviderBase *makeTrayIconProvider(TrayHost *host)
{
    return new GuiImageProvider([host](const QString &id, const QSize &s) { return host->pixmap(id.section(u'/', 0, 0), s).toImage(); }, QSize(32, 32));
}

// image://mime/<icon-name> -> themed icon for a MIME type.
static QQmlImageProviderBase *makeMimeIconProvider()
{
    return new GuiImageProvider([](const QString &id, const QSize &s) {
        // Windows has no icon theme: device icons named after a bundled one (bluetooth, headphones) use that.
        const QString bundled = QStringLiteral(":/qt/qml/Notch/src/qml/icons/%1.svg").arg(id);
        if (!QIcon::hasThemeIcon(id) && QFile::exists(bundled))
            return QIcon(bundled).pixmap(s).toImage();
        return QIcon::fromTheme(id, QIcon::fromTheme(QStringLiteral("text-x-generic"))).pixmap(s).toImage();
    }, QSize(32, 32));
}

// image://thumb/<percent-encoded file url> -> the picture scaled down to fit 96 px, for the drag pixmap
// (the drag used the full-size file, so a photo dragged out of the shelf came out huge).
class ThumbImageProvider : public QQuickImageProvider
{
public:
    ThumbImageProvider() : QQuickImageProvider(Image) {}
    QImage requestImage(const QString &id, QSize *size, const QSize &) override
    {
        QString path = QUrl(id).toLocalFile();
        if (path.isEmpty() || !QFile::exists(path))
            path = QUrl(QUrl::fromPercentEncoding(id.toUtf8())).toLocalFile();
        QImageReader reader(path);
        reader.setAutoTransform(true);
        QSize s = reader.size();
        if (s.isValid())
            reader.setScaledSize(s.scaled(96, 96, Qt::KeepAspectRatio));
        const QImage image = reader.read();
        if (size)
            *size = image.size();
        return image;
    }
};

#ifdef Q_OS_UNIX
// SIGTERM/SIGINT/SIGHUP (logout, `kill`, Ctrl+C) quit through the event loop, so aboutToQuit
// runs and locked categories are unmounted. Self-pipe: the handler itself only write()s.
static int quitPipe[2];

static void quitOnSignals(QCoreApplication &app)
{
    if (::socketpair(AF_UNIX, SOCK_STREAM, 0, quitPipe) != 0)
        return;
    auto *notifier = new QSocketNotifier(quitPipe[1], QSocketNotifier::Read, &app);
    QObject::connect(notifier, &QSocketNotifier::activated, &app, &QCoreApplication::quit);
    for (int sig : {SIGTERM, SIGINT, SIGHUP})
        std::signal(sig, [](int) { if (::write(quitPipe[0], "q", 1) < 0) {} });
}
#else
static void quitOnSignals(QCoreApplication &) {} // Windows: a closing session already ends the event loop
#endif

// image://qr/<base64url text> -> QR code (white background, so it scans in dark mode too).
class QrImageProvider : public QQuickImageProvider
{
public:
    QrImageProvider() : QQuickImageProvider(Pixmap) {}
    QPixmap requestPixmap(const QString &id, QSize *size, const QSize &requested) override
    {
        const QString text = QString::fromUtf8(QByteArray::fromBase64(id.toLatin1(), QByteArray::Base64UrlEncoding));
        QImage image;
        try {
            image = renderQr(text, requested.width() > 0 ? requested.width() : 220);
        } catch (...) { // text too long for a QR code
        }
        if (size)
            *size = image.size();
        return QPixmap::fromImage(image);
    }
};

// `notch --ui-check` listens to what QML complains about while pages load: a binding that fails, a property that is not there.
static QStringList g_uiComplaints;
static QtMessageHandler g_uiPrevHandler = nullptr;
static void uiCheckHandler(QtMsgType type, const QMessageLogContext &ctx, const QString &msg)
{
    static const QStringList bad = {QStringLiteral("TypeError"), QStringLiteral("ReferenceError"), QStringLiteral("Unable to assign"),
                                    QStringLiteral("non-existent property"), QStringLiteral("is not defined"), QStringLiteral("Binding loop"),
                                    QStringLiteral("managed by a layout"), QStringLiteral("Cannot anchor"), QStringLiteral("is not a function")};
    for (const QString &b : bad)
        if (msg.contains(b)) {
            g_uiComplaints << msg;
            break;
        }
    if (g_uiPrevHandler)
        g_uiPrevHandler(type, ctx, msg);
}

int main(int argc, char *argv[])
{
    MemoryTuner::applyEarly(); // few malloc arenas, and the software renderer if Low memory mode is on
    QQuickWindow::setDefaultAlphaBuffer(true);
    QApplication app(argc, argv);
    if (QCoreApplication::arguments().contains(QStringLiteral("--ui-check")))
        g_uiPrevHandler = qInstallMessageHandler(uiCheckHandler);
    app.setApplicationName(QStringLiteral("notch"));
    app.setDesktopFileName(QStringLiteral("notch"));
    app.setWindowIcon(QIcon(QStringLiteral(":/qt/qml/Notch/src/qml/icons/notch.png")));
    app.setApplicationVersion(QStringLiteral(NOTCH_VERSION));
    if (app.arguments().contains(QStringLiteral("--check-updates"))) { // works beside a running Notch, too // asks GitHub now and prints what it found (NOTCH_FAKE_VERSION=0.10.0 pretends to be older)
        Updates u;
        QTimer::singleShot(120000, &app, [&] { fputs("timed out\n", stdout); app.exit(1); });
        const bool install = app.arguments().contains(QStringLiteral("--install-update")); // NOTCH_UPDATE_DRYRUN=1: download and verify, but do not install
        QObject::connect(&u, &Updates::checked, &app, [&] {
            fputs(u.report().constData(), stdout);
            if (!install) return app.quit();
            u.installNow();
            if (!u.installing()) { fprintf(stdout, "install: %s\n", u.installError().toUtf8().constData()); app.quit(); }
        });
        QObject::connect(&u, &Updates::installChanged, &app, [&] {
            if (!install) return;
            fprintf(stdout, "install: %s %.0f%% %s\n", u.stage().toUtf8().constData(), u.progress() * 100, u.installError().toUtf8().constData());
            if (!u.installing()) app.quit();
        });
        u.check();
        return app.exec();
    }
    quitOnSignals(app);

#ifdef Q_OS_WIN
    // `notch --dump-discord <file>`: for 90 s, write what Discord's audio sessions do (capture / render, active or
    // not, how loud) about every 200 ms, to see how mute, deafen and leaving a call show up. Runs beside a running Notch.
    if (const int i = app.arguments().indexOf(QStringLiteral("--dump-discord")); i >= 0 && i + 1 < app.arguments().size()) {
        auto *sessions = new WinAudioSessions;
        auto *out = new QFile(app.arguments().at(i + 1));
        if (!out->open(QIODevice::WriteOnly | QIODevice::Truncate))
            return 1;
        auto *clock = new QElapsedTimer;
        clock->start();
        QTimer::singleShot(150000, &app, &QCoreApplication::quit);
        auto *tick = new QTimer(&app);
        QObject::connect(tick, &QTimer::timeout, &app, [=] {
            out->write(QByteArray::number(clock->elapsed() / 1000.0, 'f', 1) + "s " + sessions->dump() + '\n');
            out->flush();
        });
        tick->start(200);
        return app.exec();
    }
#endif

    const QString dataDir = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
                            + QStringLiteral("/notch");
    QDir().mkpath(dataDir);
    QLockFile lock(dataDir + QStringLiteral("/notch.lock"));
    if (!lock.tryLock(100)) {
        qWarning("Notch is already running");
        return 0;
    }

    NotchController controller(dataDir);
    controller.start(); // failures surface in the UI via errorMessage
    ShareController share(&controller);
    CloudController cloud(&controller, &share);
    AudioController audioIntel;
    LanguageController languages(&audioIntel);
    DocSummaryController docSummary(&controller, &audioIntel);
    VisionController vision(&controller, &audioIntel);
    AndroidMirror androidMirror(&controller);
    MattingController matting(&controller, &audioIntel);
    RecordController recorder(&controller);
    FormController forms(&controller, &share);
    KnowledgeController knowledge(&controller, &audioIntel);
    forms.setIndex([&knowledge](const QString &id, const QString &title, const QList<Knowledge::Chunk> &chunks, const QString &fp) { knowledge.indexForm(id, title, chunks, fp); },
                   [&knowledge](const QString &id) { knowledge.removeForm(id); });
    QObject::connect(&knowledge, &KnowledgeController::formsToggled, &forms, [&forms](bool on) { if (on) forms.reindexAll(); });
    NearbyController nearby(&controller);

    DesktopIntegration desktop;
    SystemEvents systemEvents;
    MediaPlayers media;
    AudioLevels audio;
    KdeConnect kdeconnect;
    Theme theme;
    ColorPicker colorPicker;
    AppDock dock;
    Activities activities;
    Wellbeing wellbeing;
    Sounds sounds;
    Lyrics lyrics;
    Karaoke karaoke;
    GamingMode gaming;
    PanelBar panelBar;
    QuickSettings quick;
    SystemStats sysstats;
    ClipboardHistory clipboardHistory;
    MemoryTuner memtune;
    Monitors monitors;
    PhotoBooth photoBooth(&controller);
    QObject::connect(&clipboardHistory, &ClipboardHistory::keepRequested, &controller, [&](const QString &name, const QString &mime, const QByteArray &bytes) {
        controller.keepBytes(name, mime, bytes, QObject::tr("Clipboard"));
    });
    AppMenu appMenu;
    TrayHost trayHost;
    Launcher launcher(&dock);
    Doomscroll doomscroll(&dock, &media, &wellbeing);
    Tasks tasks;
    TaskSuggestController taskSuggest(&controller, &audioIntel, &tasks);
    TranslateController translator(&controller, &audioIntel);
    ApiTester apiTester;
    SshManager sshManager;
    DatabaseManager dbManager;
    CodingAgent codingAgent;
    Prayer prayer;
    Updates updates;
    Assistant assistant(&launcher, &tasks, &quick, &media, &activities, &controller);
    AssistantChat assistantChat(&assistant, &tasks, &controller, &audioIntel, &knowledge);
    QObject::connect(&tasks, &Tasks::changed, &knowledge, [&] { knowledge.syncTasks(tasks.list()); });
    QObject::connect(&clipboardHistory, &ClipboardHistory::countChanged, &knowledge, [&] { knowledge.syncClipboard(clipboardHistory.textEntries()); });
    QObject::connect(&knowledge, &KnowledgeController::changed, &knowledge, [&] { if (knowledge.indexClipboard()) knowledge.syncClipboard(clipboardHistory.textEntries()); });
    QObject::connect(&audioIntel, &AudioController::freeModelsRequested, &app, [&] { knowledge.freeNow(); assistantChat.freeNow(); assistant.releaseIdle(); });
    // `notch --assistant-say "buka firefox"`: what the words would do (nothing is done); `--assistant-wav file.wav`: the same from a
    // 16 kHz mono 16-bit recording, through whisper (the model must be downloaded).
    if (const int i = app.arguments().indexOf(QStringLiteral("--assistant-say")); i >= 0 && i + 1 < app.arguments().size()) {
        const auto in = AssistantModel::parse(app.arguments().at(i + 1));
        printf("%s\n", qPrintable(in.kind == AssistantModel::Kind::Unknown ? QStringLiteral("not understood") : QStringLiteral("would ") + assistant.describe(in)));
        return 0;
    }
    if (app.arguments().contains(QStringLiteral("--assistant-listen"))) { // listens once through the microphone and prints what happens
        QObject::connect(&assistant, &Assistant::stateChanged, &app, [&] { printf("state: %s  %s\n", qPrintable(assistant.state()), qPrintable(assistant.result())); fflush(stdout); if (assistant.state() == QLatin1String("done") || assistant.state() == QLatin1String("error")) { printf("heard: %s\n", qPrintable(assistant.heard())); app.quit(); } });
        assistant.setEnabled(true);
        QTimer::singleShot(0, &assistant, &Assistant::start);
        QTimer::singleShot(30000, &app, &QCoreApplication::quit);
        return app.exec();
    }
    // `notch --assistant-eval [percent] [rounds]`: how many of the sample sentences are understood as written, and with `percent` of
    // their long words garbled the way a recognizer garbles them (default 25 %, 8 rounds); the sentences that fail are listed.
    if (const int i = app.arguments().indexOf(QStringLiteral("--assistant-eval")); i >= 0) {
        const int percent = i + 1 < app.arguments().size() ? app.arguments().at(i + 1).toInt() : 25;
        const int rounds = i + 2 < app.arguments().size() ? app.arguments().at(i + 2).toInt() : 8;
        const auto clean = AssistantCorpus::evaluate(0);
        const auto noisy = AssistantCorpus::evaluate(percent, rounds);
        printf("as written: %d / %d (%.1f %%)\n", clean.right, clean.total, 100.0 * clean.right / qMax(1, clean.total));
        for (const QString &w : clean.wrong)
            printf("  %s\n", qPrintable(w));
        printf("%d %% garbled: %d / %d (%.1f %%)\n", percent, noisy.right, noisy.total, 100.0 * noisy.right / qMax(1, noisy.total));
        for (int k = 0; k < noisy.wrong.size() && k < 25; ++k)
            printf("  %s\n", qPrintable(noisy.wrong.at(k)));
        return 0;
    }
    if (const int i = app.arguments().indexOf(QStringLiteral("--assistant-wav")); i >= 0 && i + 1 < app.arguments().size()) {
        const QString text = assistant.transcribeFile(app.arguments().at(i + 1));
        const auto in = AssistantModel::parse(text);
        printf("heard: %s  (sure %.0f %%)\n%s\n", qPrintable(text), 100.0 * assistant.lastConfidence(), qPrintable(in.kind == AssistantModel::Kind::Unknown ? QStringLiteral("not understood") : QStringLiteral("would ") + assistant.describe(in)));
        return 0;
    }
    if (const int i = app.arguments().indexOf(QStringLiteral("--dump-menu")); i >= 0 && i + 1 < app.arguments().size()) { // the menu of a process, for checking
        fputs(appMenu.dump(app.arguments().at(i + 1).toLongLong()).constData(), stdout);
        return 0;
    }
    QObject::connect(&dock, &AppDock::activeAppChanged, &appMenu, [&] { appMenu.setPid(dock.activePid()); });
    if (const int i = app.arguments().indexOf(QStringLiteral("--doom-debug")); i >= 0 && i + 1 < app.arguments().size()) { // `--doom-debug instagram 1200`: pretend to scroll it for 20 minutes, print what it says
        doomscroll.debugFeed(app.arguments().at(i + 1), i + 2 < app.arguments().size() ? app.arguments().at(i + 2).toInt() : 1200);
        printf("site=%s minutes=%d swipes=%d reminding=%d\n%s\n", qPrintable(doomscroll.site()), doomscroll.minutes(), doomscroll.swipes(), doomscroll.reminding(), qPrintable(doomscroll.message()));
        return 0;
    }
    if (app.arguments().contains(QStringLiteral("--dump-tray"))) { // the tray items it sees
        QTimer::singleShot(1500, &app, [&] { fputs(trayHost.dump().constData(), stdout); app.quit(); });
        return app.exec();
    }
    if (app.arguments().contains(QStringLiteral("--dump-quick"))) { // what Quick Settings sees, for checking it on a computer
        QTimer::singleShot(600, &app, [&] { fputs(quick.dump().constData(), stdout); app.quit(); });
        return app.exec();
    }
    // "Full screen" for gaming mode is any app that fills the screen: a maximised one looks the same.
    const auto fillsScreen = [&] { gaming.setFullScreen(dock.coveringActive()); };
    QObject::connect(&dock, &AppDock::coveringChanged, &gaming, fillsScreen);
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &karaoke, &Karaoke::stop);
    QObject::connect(&media, &MediaPlayers::changed, &lyrics, [&] {
        lyrics.track(media.active() ? media.artist() : QString(), media.active() ? media.title() : QString(), media.album(), media.lengthMs());
    });
    DesktopNotifications desktopNotifications;
    QObject::connect(&colorPicker, &ColorPicker::picked, &controller, &NotchController::addColor);

    // Sound effects: wired here, once, rather than in each screen's notch.
    // A game (or any app) in full screen keeps its keys: the search shortcut is let go while one is in front, taken back after.
    QObject::connect(&dock, &AppDock::fullScreenChanged, &launcher, [&] { launcher.setSearchSuspended(dock.fullScreenActive()); });
    // A watched port with an alert went up or down: a toast in the notch (not while gaming mode keeps it away: toasts are held back then).
    QObject::connect(&apiTester, &ApiTester::portStateChanged, &controller, [&](int port, bool open, const QString &process) {
        controller.notice(open ? QObject::tr("Port :%1 is up").arg(port) : QObject::tr("Port :%1 went down").arg(port),
                          open ? (process.isEmpty() ? QObject::tr("Something is listening again") : process) : QObject::tr("Nothing is listening on it any more"),
                          QStringLiteral("server"), QString());
    });
    sounds.setSilencer([&] { return gaming.muting(); }); // only Gaming mode mutes; the plain "hide in full screen" does not
    sounds.setBusyChecks([&] { return !activities.micApps().isEmpty(); }, [&] { return dock.fullScreenActive(); });
    auto play = [&](const char *name) { return [&sounds, name] { sounds.play(QString::fromLatin1(name)); }; };
    QObject::connect(&controller, &NotchController::sound, &sounds, &Sounds::play);
    QObject::connect(&colorPicker, &ColorPicker::picked, &sounds, play("pick"));
    QObject::connect(&dock, &AppDock::trashEmptied, &sounds, play("trash"));
    QObject::connect(&activities, &Activities::timerFinished, &sounds, play("timer"));
    QObject::connect(&wellbeing, &Wellbeing::reminder, &sounds, play("stretch"));
    QObject::connect(&wellbeing, &Wellbeing::eyeBreak, &sounds, play("stretch"));
    QObject::connect(&wellbeing, &Wellbeing::breakOver, &sounds, play("break-over"));
    QObject::connect(&nearby, &NearbyController::incomingRequest, &sounds, play("notify"));
    QObject::connect(&nearby, &NearbyController::transferDone, &sounds, [&](const QString &direction) {
        if (direction == QLatin1String("out"))
            sounds.play(QStringLiteral("send"));
    });
    QObject::connect(&kdeconnect, &KdeConnect::sent, &sounds, [&](int, const QString &, const QString &error) {
        if (error.isEmpty())
            sounds.play(QStringLiteral("send"));
    });
    QObject::connect(&kdeconnect, &KdeConnect::phoneCall, &sounds, [&](const QString &event) {
        if (event == QLatin1String("ringing") && activities.phoneAlerts())
            sounds.playRing();
        else
            sounds.stopRing();
        if (event == QLatin1String("missedCall") && activities.phoneAlerts())
            sounds.play(QStringLiteral("notify"));
    });
    QObject::connect(&kdeconnect, &KdeConnect::phoneNotification, &sounds, [&] {
        if (activities.phoneAlerts())
            sounds.play(QStringLiteral("notify"));
    });
    QObject::connect(&desktopNotifications, &DesktopNotifications::notification, &sounds, play("notify"));
    QObject::connect(&systemEvents, &SystemEvents::alert, &sounds, [&](const QString &kind, const QString &title) {
        if (!controller.alerts())
            return;
        // Plugged in: "charging" titled "Charging"; unplugged: "battery" on Linux, "charging" titled "On battery" on Windows.
        if (kind == QLatin1String("charging") || kind == QLatin1String("battery"))
            sounds.play(kind == QLatin1String("charging") && title == SystemEvents::tr("Charging") ? QStringLiteral("plug-in")
                                                                                                : QStringLiteral("plug-out"));
        else if (kind == QLatin1String("bluetooth"))
            sounds.play(QStringLiteral("device"));
        else if (kind == QLatin1String("lowbattery"))
            sounds.play(QStringLiteral("warning"));
    });
    const auto applyGlass = [&] {
        theme.setGlass(activities.glass(), activities.glassStrength(), desktop.canBlur());
        theme.setCorners(activities.cornerScale());
    };
    applyGlass();
    QObject::connect(&activities, &Activities::settingsChanged, &theme, applyGlass);
    theme.setMode(controller.themeMode());
    theme.setStyle(controller.uiStyle());
    QObject::connect(&controller, &NotchController::uiStyleChanged, &theme, [&] {
        theme.setStyle(controller.uiStyle());
    });
    QObject::connect(&controller, &NotchController::themeModeChanged, &theme, [&] { theme.setMode(controller.themeMode()); });
    QObject::connect(&kdeconnect, &KdeConnect::received, &controller, &NotchController::addReceived);
    QQmlApplicationEngine engine;
    CoverCache coverCache; // one decode per cover, shared by the capsule, the toast and the card (services/CoverCache.h)
    engine.addImageProvider(QStringLiteral("cover"), CoverCache::makeProvider(&coverCache));
    engine.addImageProvider(QStringLiteral("mime"), makeMimeIconProvider());
    engine.addImageProvider(QStringLiteral("tray"), makeTrayIconProvider(&trayHost));
    engine.addImageProvider(QStringLiteral("qr"), new QrImageProvider);
    engine.addImageProvider(QStringLiteral("phone"), androidMirror.makeProvider());
    engine.addImageProvider(QStringLiteral("thumb"), new ThumbImageProvider);
    engine.addImageProvider(QStringLiteral("appicon"), makeDockIconProvider(&dock));
    engine.rootContext()->setContextProperty(QStringLiteral("share"), &share);
    engine.rootContext()->setContextProperty(QStringLiteral("cloud"), &cloud);
    engine.rootContext()->setContextProperty(QStringLiteral("nearby"), &nearby);
    engine.rootContext()->setContextProperty(QStringLiteral("notch"), &controller);
    engine.rootContext()->setContextProperty(QStringLiteral("desktop"), &desktop);
    engine.rootContext()->setContextProperty(QStringLiteral("systemEvents"), &systemEvents);
    engine.rootContext()->setContextProperty(QStringLiteral("media"), &media);
    engine.rootContext()->setContextProperty(QStringLiteral("audio"), &audio);
    engine.rootContext()->setContextProperty(QStringLiteral("audioIntel"), &audioIntel);
    engine.rootContext()->setContextProperty(QStringLiteral("docSummary"), &docSummary);
    engine.rootContext()->setContextProperty(QStringLiteral("vision"), &vision);
    engine.rootContext()->setContextProperty(QStringLiteral("androidMirror"), &androidMirror);
    engine.rootContext()->setContextProperty(QStringLiteral("matting"), &matting);
    recorder.setEngine(&engine);
    engine.rootContext()->setContextProperty(QStringLiteral("recorder"), &recorder);
    engine.rootContext()->setContextProperty(QStringLiteral("forms"), &forms);
    engine.rootContext()->setContextProperty(QStringLiteral("knowledge"), &knowledge);
    engine.rootContext()->setContextProperty(QStringLiteral("languages"), &languages);
    engine.rootContext()->setContextProperty(QStringLiteral("kdeconnect"), &kdeconnect);
    engine.rootContext()->setContextProperty(QStringLiteral("theme"), &theme);
    engine.rootContext()->setContextProperty(QStringLiteral("colorPicker"), &colorPicker);
    engine.rootContext()->setContextProperty(QStringLiteral("dock"), &dock);
    engine.rootContext()->setContextProperty(QStringLiteral("activities"), &activities);
    engine.rootContext()->setContextProperty(QStringLiteral("sysstats"), &sysstats);
    engine.rootContext()->setContextProperty(QStringLiteral("clipboardHistory"), &clipboardHistory);
    memtune.setEngine(&engine);
    engine.rootContext()->setContextProperty(QStringLiteral("memtune"), &memtune);
    engine.rootContext()->setContextProperty(QStringLiteral("monitors"), &monitors);
    engine.rootContext()->setContextProperty(QStringLiteral("coverCache"), &coverCache);
    engine.rootContext()->setContextProperty(QStringLiteral("photoBooth"), &photoBooth);
    engine.rootContext()->setContextProperty(QStringLiteral("wellbeing"), &wellbeing);
    engine.rootContext()->setContextProperty(QStringLiteral("sounds"), &sounds);
    engine.rootContext()->setContextProperty(QStringLiteral("lyrics"), &lyrics);
    engine.rootContext()->setContextProperty(QStringLiteral("karaoke"), &karaoke);
    engine.rootContext()->setContextProperty(QStringLiteral("gaming"), &gaming);
    engine.rootContext()->setContextProperty(QStringLiteral("topbar"), &panelBar);
    engine.rootContext()->setContextProperty(QStringLiteral("quick"), &quick);
    engine.rootContext()->setContextProperty(QStringLiteral("appMenu"), &appMenu);
    engine.rootContext()->setContextProperty(QStringLiteral("trayHost"), &trayHost);
    engine.rootContext()->setContextProperty(QStringLiteral("launcher"), &launcher);
    engine.rootContext()->setContextProperty(QStringLiteral("doomscroll"), &doomscroll);
    engine.rootContext()->setContextProperty(QStringLiteral("updates"), &updates);
    engine.rootContext()->setContextProperty(QStringLiteral("assistant"), &assistant);
    engine.rootContext()->setContextProperty(QStringLiteral("tasks"), &tasks);
    QObject::connect(&vision, &VisionController::textForTasks, &taskSuggest, [&taskSuggest](const QString &id, const QString &name, const QString &text) { taskSuggest.findInText(id, name, text); });
    engine.rootContext()->setContextProperty(QStringLiteral("taskSuggest"), &taskSuggest);
    engine.rootContext()->setContextProperty(QStringLiteral("translator"), &translator);
    engine.rootContext()->setContextProperty(QStringLiteral("assistantChat"), &assistantChat);
    engine.rootContext()->setContextProperty(QStringLiteral("apiTester"), &apiTester);
    engine.rootContext()->setContextProperty(QStringLiteral("sshManager"), &sshManager);
    engine.rootContext()->setContextProperty(QStringLiteral("dbManager"), &dbManager);
    engine.rootContext()->setContextProperty(QStringLiteral("codingAgent"), &codingAgent);
    engine.rootContext()->setContextProperty(QStringLiteral("prayer"), &prayer);
    engine.rootContext()->setContextProperty(QStringLiteral("desktopNotifications"), &desktopNotifications);

    // One Notch per monitor, following hotplug.
    QQmlComponent notchWindow(&engine, "Notch", "Main");
    QHash<QScreen *, QQuickWindow *> windows;
    // The agent finished, needs an Apply / Run, wrote a plan or hit an error: a toast in the notch, unless Dev is open in front of you.
    QObject::connect(&codingAgent, &CodingAgent::agentEvent, &controller, [&](const QString &, const QString &title, const QString &detail, const QString &icon) {
        const QWindow *w = windows.isEmpty() ? nullptr : windows.constBegin().value();
        if (w && w->property("mode").toString() == QLatin1String("open") && w->property("page").toString() == QLatin1String("dev")) return;
        controller.notice(title, detail, icon, QString());
    });
    // A command the person ran with ! in Dev -> Agent finished while the panel was closed (or on another page): a toast says how it went.
    QObject::connect(&codingAgent, &CodingAgent::shellFinished, &controller, [&](const QString &command, int code) {
        const QWindow *w = windows.isEmpty() ? nullptr : windows.constBegin().value();
        if (w && w->property("mode").toString() == QLatin1String("open") && w->property("page").toString() == QLatin1String("dev")) return;
        controller.notice(code == 0 ? QObject::tr("Command finished") : QObject::tr("Command failed (exit %1)").arg(code), command.left(80),
                          QStringLiteral("server"), QString());
    });
    // And one app dock per monitor on the edge chosen in Settings, shown while the dock is switched on.
    QQmlComponent dockWindow(&engine, "Notch", "Dock");
    QHash<QScreen *, QQuickWindow *> docks;
    // And a status bar along the top of each monitor (Settings → Panel). Created before the notch, so the notch draws above it.
    QQmlComponent barWindow(&engine, "Notch", "Bar");
    QHash<QScreen *, QQuickWindow *> bars;
    if (const int i = app.arguments().indexOf(QStringLiteral("--super-key")); i >= 0) { // who gets the Windows key: status | on | off
        const QString what = i + 1 < app.arguments().size() ? app.arguments().at(i + 1) : QStringLiteral("status");
        if (what == QLatin1String("on"))
            launcher.setSuperKey(true);
        else if (what == QLatin1String("off"))
            launcher.setSuperKey(false);
        fputs(launcher.superKeyReport().constData(), stdout);
        return 0;
    }
    QObject::connect(&panelBar, &PanelBar::changed, &launcher, [&] { // no bar or no launcher button: the key goes back to Plasma
        if ((!panelBar.enabled() || !panelBar.launcher()) && launcher.superKey())
            launcher.setSuperKey(false);
    });
    QObject::connect(&launcher, &Launcher::toggleRequested, &app, [&bars] { // the Super key: on the screen the pointer is on
        QQuickWindow *target = nullptr;
        const QScreen *at = QGuiApplication::screenAt(QCursor::pos());
        for (auto it = bars.cbegin(); it != bars.cend(); ++it)
            if (it.key() == at || !target)
                target = it.value();
        if (target)
            QMetaObject::invokeMethod(target, "toggleLauncher");
    });
#ifdef Q_OS_WIN
    SearchHotkey searchHotkey; // Shift + Space
    const auto applySearchKey = [&] {
        const bool ok = searchHotkey.setKey(launcher.searchKey(), launcher.searchEnabled() && !launcher.searchSuspended());
        launcher.setSearchNote(ok ? QString() : QObject::tr("Another program (or Windows itself) already uses %1, so it cannot open the search. Pick another key.").arg(launcher.searchKeyLabel()));
    };
    QObject::connect(&searchHotkey, &SearchHotkey::pressed, &launcher, &Launcher::openSearch);
    QObject::connect(&launcher, &Launcher::searchEnabledChanged, &launcher, applySearchKey);
    applySearchKey();
#endif
    QObject::connect(&launcher, &Launcher::searchRequested, &app, [&windows] { // Shift + Space: the search drops down from the notch on the screen the pointer is on
        QQuickWindow *target = nullptr;
        const QScreen *at = QGuiApplication::screenAt(QCursor::pos());
        for (auto it = windows.cbegin(); it != windows.cend(); ++it)
            if (it.key() == at || !target)
                target = it.value();
        if (target)
            QMetaObject::invokeMethod(target, "openSearch");
    });
    auto addScreen = [&](QScreen *screen) {
        // this monitor's own say over the status bar and the dock (Settings → Monitors), else the general settings
        const QString screenName = screen->name();
        const auto barOn = [&monitors, &panelBar, screenName] { return MonitorModel::flagFor(monitors.option(screenName, QStringLiteral("bar")), panelBar.enabled()); };
        const auto dockOn = [&monitors, &dock, screenName] { return MonitorModel::flagFor(monitors.option(screenName, QStringLiteral("dock")), dock.enabled()); };
        // The status bar exists only while it is switched on for this monitor: a hidden window still holds its whole QML tree and
        // its graphics resources, so switching it off destroys it, and switching it on builds it again.
        const auto syncBar = [&bars, &barWindow, &desktop, &panelBar, screen, barOn] {
            QQuickWindow *bar = bars.value(screen);
            if (!barOn()) {
                if (bar) {
                    bars.remove(screen);
                    desktop.setBarReserve(bar, 0);
                    bar->hide();
                    bar->deleteLater(); // later: the change may come from a click inside this very window
                }
                return;
            }
            if (!bar) {
                bar = qobject_cast<QQuickWindow *>(barWindow.create());
                if (!bar) {
                    qCritical().noquote() << barWindow.errorString();
                    return;
                }
                bar->setScreen(screen);
                desktop.attachBar(bar);
                bars.insert(screen, bar);
            }
            desktop.setBarReserve(bar, panelBar.behavior() == QLatin1String("always") && panelBar.reserve() ? panelBar.height() : 0);
            bar->setVisible(true);
        };
        syncBar(); // before the notch, so the notch draws above it
        auto *window = qobject_cast<QQuickWindow *>(notchWindow.create());
        if (!window) {
            qCritical().noquote() << notchWindow.errorString();
            return;
        }
        window->setScreen(screen);
        desktop.attach(window);
        desktop.setAboveBar(window, barOn()); // the bar must not cover the notch panel
        window->show();
        windows.insert(screen, window);
        // the bar first (it may have just been built), then the notch back above it
        const auto aboveBar = [window, &desktop, barOn, syncBar] { syncBar(); desktop.setAboveBar(window, barOn()); };
        QObject::connect(&panelBar, &PanelBar::changed, window, aboveBar);
        QObject::connect(&monitors, &Monitors::changed, window, aboveBar);
        if (!QGuiApplication::platformName().startsWith(QLatin1String("wayland"))) {
            // The bar can slip over the notch again (a full-screen app closing, Windows re-sorting topmost windows):
            // look now and then, and leave it alone while one of the notch's own menus is open.
            // Windows especially: a Tool window can lose topmost or vanish behind peers after the shell re-sorts
            // z-order or an app restores. Bring it back; menus must stay reachable (raise when they open, not here).
            // One timer does both (raising it on top also puts it above the bar): one wake-up instead of two.
            auto *notchGuard = new QTimer(window);
            notchGuard->setInterval(2000);
            QObject::connect(notchGuard, &QTimer::timeout, window, [window, &desktop] {
                if (!window->isVisible())
                    window->show(); // nothing legitimate hides it; syncScreens rebuilds only after a screen change
                if (!window->property("anyMenu").toBool())
                    desktop.raiseOnTop(window);
            });
            notchGuard->start();
        }

        // The dock, like the bar, exists only while it is switched on for this monitor (a hidden one kept its QML and graphics).
        const auto syncDock = [&docks, &dockWindow, &dock, &desktop, screen, dockOn] {
            QQuickWindow *dockView = docks.value(screen);
            if (!dockOn()) {
                if (dockView) {
                    docks.remove(screen);
                    dockView->hide();
                    dockView->deleteLater(); // later: the switch may have been flipped from the dock's own menu
                }
                return;
            }
            if (dockView) {
                dockView->setVisible(true);
                return;
            }
            dockView = qobject_cast<QQuickWindow *>(dockWindow.create());
            if (!dockView) {
                qCritical().noquote() << dockWindow.errorString();
                return;
            }
            dockView->setScreen(screen);
            desktop.attachDock(dockView, dock.position());
            dockView->setVisible(true);
            // Another edge: hide, re-anchor, show again (queued so the window has taken its new size from QML).
            QObject::connect(&dock, &AppDock::positionChanged, dockView, [dockView, &dock, &desktop] {
                dockView->hide();
                desktop.moveDock(dockView, dock.position());
                dockView->setVisible(true);
            }, Qt::QueuedConnection);
            if (!QGuiApplication::platformName().startsWith(QLatin1String("wayland"))) {
                // Same drift as the notch on Windows: keep the dock on top and shown while it exists.
                auto *dockGuard = new QTimer(dockView);
                dockGuard->setInterval(2000);
                QObject::connect(dockGuard, &QTimer::timeout, dockView, [dockView, &desktop] {
                    if (!dockView->isVisible())
                        dockView->show();
                    desktop.raiseOnTop(dockView);
                });
                dockGuard->start();
            }
            docks.insert(screen, dockView);
        };
        syncDock();
        QObject::connect(&dock, &AppDock::enabledChanged, window, syncDock, Qt::QueuedConnection);
        QObject::connect(&monitors, &Monitors::changed, window, syncDock, Qt::QueuedConnection);
    };
    for (QScreen *screen : app.screens())
        if (monitors.shown(screen)) // a monitor switched off in Settings has no notch, bar or dock
            addScreen(screen);
    if (windows.isEmpty())
        return 1;
    // Plugging or unplugging a monitor makes the compositor re-lay the outputs, and the notch on one that was already there can end up
    // on the wrong output or unmapped. So after every change (once the outputs settle) each screen is checked: it needs its own
    // visible notch window; one that is missing, hidden or tied to another screen is made again.
    auto dropScreen = [&](QScreen *screen) {
        delete windows.take(screen);
        delete docks.take(screen);
        delete bars.take(screen);
    };
    auto syncScreens = [&] {
        const QList<QScreen *> screens = app.screens();
        for (QScreen *s : windows.keys())
            if (!screens.contains(s) || !monitors.shown(s))
                dropScreen(s);
        for (QScreen *s : screens) {
            if (!monitors.shown(s))
                continue;
            const QQuickWindow *w = windows.value(s);
            if (!w || w->screen() != s || !w->isVisible()) {
                dropScreen(s);
                addScreen(s);
            }
        }
    };
    auto *screenSettle = new QTimer(&app);
    screenSettle->setSingleShot(true);
    screenSettle->setInterval(600);
    QObject::connect(screenSettle, &QTimer::timeout, &app, syncScreens);
    QObject::connect(&app, &QGuiApplication::screenAdded, &app, [&](QScreen *) { syncScreens(); screenSettle->start(); });
    QObject::connect(&app, &QGuiApplication::screenRemoved, &app, [&](QScreen *) { syncScreens(); screenSettle->start(); });
    QObject::connect(&app, &QGuiApplication::primaryScreenChanged, &app, [&](QScreen *) { screenSettle->start(); });
    // A monitor switched on or off in Settings: queued, because the click came from a window that may be the one that goes away.
    QObject::connect(&monitors, &Monitors::changed, &app, [&] { syncScreens(); screenSettle->start(); }, Qt::QueuedConnection);

    // `notch --shot file.png` (offscreen, software rendering): the status bar with Quick Settings open, saved as a picture,
    // to see the layout where nobody is looking at a screen.
    if (const int i = app.arguments().indexOf(QStringLiteral("--shot")); i >= 0 && i + 1 < app.arguments().size()) {
        const QString path = app.arguments().at(i + 1);
        QTimer::singleShot(1200, &app, [&bars, &app, path] {
            QQuickWindow *bar = bars.isEmpty() ? nullptr : bars.constBegin().value();
            if (!bar)
                return app.quit();
            bar->setProperty(app.arguments().contains(QStringLiteral("--launcher")) ? "launcherOpen" : "quickOpen", true);
            QTimer::singleShot(900, &app, [bar, &app, path] { bar->grabWindow().save(path); app.quit(); });
        });
    }
    // `notch --shot-menu file.png <pid> [menu index]`: the status bar with that process's menu pulled down.
    if (const int i = app.arguments().indexOf(QStringLiteral("--shot-menu")); i >= 0 && i + 2 < app.arguments().size()) {
        const QString path = app.arguments().at(i + 1);
        const qint64 pid = app.arguments().at(i + 2).toLongLong();
        const int index = i + 3 < app.arguments().size() ? app.arguments().at(i + 3).toInt() : 0;
        appMenu.setPid(pid);
        QTimer::singleShot(2500, &app, [&bars, &app, path, index] {
            QQuickWindow *bar = bars.isEmpty() ? nullptr : bars.constBegin().value();
            if (!bar)
                return app.quit();
            bar->setProperty("menuX", 60);
            bar->setProperty("menuOpen", index);
            QTimer::singleShot(900, &app, [bar, &app, path] { bar->grabWindow().save(path); app.quit(); });
        });
    }
    // `notch --shot-page file.png <timer|color|shelf|tasks|capsule>`: the open panel on that page, the same way.
    if (const int i = app.arguments().indexOf(QStringLiteral("--shot-page")); i >= 0 && i + 2 < app.arguments().size()) {
        const QString path = app.arguments().at(i + 1), page = app.arguments().at(i + 2);
        QTimer::singleShot(1200, &app, [&windows, &app, &activities, &doomscroll, &assistant, &assistantChat, &audioIntel, &recorder, &androidMirror, &engine, path, page] {
            QQuickWindow *w = windows.isEmpty() ? nullptr : windows.constBegin().value();
            if (!w)
                return app.quit();
            if (page == QLatin1String("doom")) { // twenty minutes of Instagram, and the warning it brings
                doomscroll.debugFeed(QStringLiteral("instagram"), 1200);
                return QTimer::singleShot(1500, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
            }
            if (page == QLatin1String("timer-run")) // a 25 minute timer running, to see the ring
                activities.startTimer(25 * 60, QStringLiteral("Tea"));
            if (page.startsWith(QLatin1String("assistant-"))) { // the voice assistant in the capsule: assistant-listening | -thinking | -done | -error
                const QString st = page.mid(10);
                assistant.debugShow(st, 0.55, st == QLatin1String("thinking") || st == QLatin1String("done") ? QStringLiteral("buka firefox") : QString(),
                                    st == QLatin1String("done") ? QStringLiteral("Opening Firefox") : st == QLatin1String("error") ? QStringLiteral("I did not understand that.") : QString());
                return QTimer::singleShot(900, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
            }
            if (page.startsWith(QLatin1String("toast-"))) { // one notification, for a picture
                QMetaObject::invokeMethod(w, "debugToast", Q_ARG(QVariant, page.mid(6)), Q_ARG(QVariant, qEnvironmentVariable("NOTCH_DEBUG_ART")));
                return QTimer::singleShot(qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") > 0 ? qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") : 1800, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
            }
            if (page == QLatin1String("record-live")) { // the closed notch while the screen recorder runs (the state is made up: nothing is captured)
                recorder.publishState(QStringLiteral("recording"), 161, false);
                return QTimer::singleShot(qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") > 0 ? qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") : 1800, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
            }
            if (page == QLatin1String("capsule")) // the closed notch as it rests (set capsuleMode=capsule in activities.conf)
                return QTimer::singleShot(qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") > 0 ? qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") : 1800, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
            w->setProperty("pinned", true);
            if (page.startsWith(QLatin1String("share-"))) { // the share dialog after Share: share-ready | share-pin | share-many | share-list
                QMetaObject::invokeMethod(w, "debugShareReady", Q_ARG(QVariant, page.mid(6)));
                return QTimer::singleShot(qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") > 0 ? qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") : 2500, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
            }
            if (page == QLatin1String("share")) {
                QMetaObject::invokeMethod(w, "debugShare");
                return QTimer::singleShot(1200, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
            }
            if (page.startsWith(QLatin1String("dev-"))) { // a Dev tab: dev-agent | dev-agent-config
                w->setProperty("page", QStringLiteral("dev"));
                QMetaObject::invokeMethod(w, "debugDev", Q_ARG(QVariant, page.mid(4)));
                return QTimer::singleShot(qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") > 0 ? qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") : 2000, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
            }
            if (page.startsWith(QLatin1String("audio-"))) { // a recording open on the Audio page: audio-<id>; NOTCH_SHOT_TAB=summary|transcript|actions
                audioIntel.open(page.mid(6).toLongLong());
                w->setProperty("page", QStringLiteral("audio"));
                return QTimer::singleShot(qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") > 0 ? qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") : 1800, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
            }
            if (page == QLatin1String("chat-demo") || page == QLatin1String("chat-working") || page == QLatin1String("chat")) { // the talk page; chat-demo has a talk to look at
                if (page == QLatin1String("chat-demo") || page == QLatin1String("chat-working"))
                    assistantChat.debugFill(page == QLatin1String("chat-working"));
                w->setProperty("page", QStringLiteral("assistant"));
                return QTimer::singleShot(qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") > 0 ? qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") : 2200, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
            }
            if (page.startsWith(QLatin1String("docs-"))) { // the Documents page with a PDF of the shelf chosen: docs-<item id>
                if (page == QLatin1String("docs-forms")) { // the Forms tab; NOTCH_SHOT_ACTION=edit | share | answers
                    w->setProperty("docsTab", QStringLiteral("forms"));
                    w->setProperty("docsAction", qEnvironmentVariable("NOTCH_SHOT_ACTION"));
                    w->setProperty("docsPick", QStringLiteral("forms"));
                    w->setProperty("page", QStringLiteral("docs"));
                    return QTimer::singleShot(qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") > 0 ? qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") : 2200, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
                }
                const bool tools = page.mid(5).startsWith(QLatin1String("tools-")); // docs-tools-<id>: the PDF tools tab
                w->setProperty("docsTab", tools ? QStringLiteral("tools") : QString());
                w->setProperty("docsAction", qEnvironmentVariable("NOTCH_SHOT_ACTION")); // for a picture of one action: mark | stamp | protect
                w->setProperty("docsPick", page.mid(tools ? 11 : 5));
                w->setProperty("page", QStringLiteral("docs"));
                return QTimer::singleShot(qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") > 0 ? qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") : 2200, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
            }
            if (page == QLatin1String("phone-live")) { // the real path with an adb of your own on the PATH (a script that plays one): refresh, show, touch, then a picture of the window
                androidMirror.refresh();
                QTimer::singleShot(1000, &app, [&androidMirror] { androidMirror.mirror(QStringLiteral("FAKE1")); });
                QTimer::singleShot(3500, &app, [&androidMirror] {
                    androidMirror.tap(0.5, 0.5);
                    androidMirror.swipe(0.5, 0.8, 0.5, 0.2, 300);
                    androidMirror.key(QStringLiteral("home"));
                    androidMirror.typeText(QStringLiteral("hello world"));
                    androidMirror.screenshot();
                    androidMirror.startRecording();
                });
                return QTimer::singleShot(6200, &app, [&androidMirror, &engine, &app, path] {
                    fprintf(stderr, "phone-live state=%s revision=%d frame=%dx%d recording=%d error='%s'\n", qPrintable(androidMirror.state()), androidMirror.revision(), androidMirror.frameWidth(), androidMirror.frameHeight(), androidMirror.recording(), qPrintable(androidMirror.error()));
                    for (QObject *o : engine.rootObjects())
                        if (o->objectName() == QLatin1String("phoneWindow"))
                            qobject_cast<QQuickWindow *>(o)->grabWindow().save(path);
                    androidMirror.stopRecording();
                    QTimer::singleShot(4000, &app, &QCoreApplication::quit);
                });
            }
            if (page.startsWith(QLatin1String("phone-"))) { // phone-setup | phone-setup-none (the Camera page) | phone-window (the window of its own)
                androidMirror.debugShow(page == QLatin1String("phone-setup-none") ? QStringLiteral("none") : page == QLatin1String("phone-window") ? QStringLiteral("window") : QStringLiteral("devices"));
                w->setProperty("cameraSection", QStringLiteral("phone"));
                w->setProperty("page", QStringLiteral("camera"));
                QQuickWindow *shot = w;
                if (page == QLatin1String("phone-window"))
                    for (QObject *o : engine.rootObjects())
                        if (o->objectName() == QLatin1String("phoneWindow"))
                            shot = qobject_cast<QQuickWindow *>(o);
                return QTimer::singleShot(1800, &app, [shot, &app, path] { shot->grabWindow().save(path); app.quit(); });
            }
            if (page == QLatin1String("camera-record-test")) { // records the camera alone for a few seconds, for real, and says how it went
                w->setProperty("cameraSection", QStringLiteral("record"));
                w->setProperty("page", QStringLiteral("camera"));
                QObject::connect(&recorder, &RecordController::stateChanged, &app, [&recorder] { fprintf(stderr, "record-test phase=%s elapsed=%d\n", qPrintable(recorder.phase()), recorder.elapsed()); });
                QObject::connect(&recorder, &RecordController::finished, &app, [w, &app, path](const QString &error) {
                    fprintf(stderr, "record-test finished: %s\n", error.isEmpty() ? "ok" : qPrintable(error));
                    QTimer::singleShot(800, &app, [w, &app, path, error] { w->grabWindow().save(path); app.exit(error.isEmpty() ? 0 : 1); });
                });
                QTimer::singleShot(4000, &app, [w] {
                    QVariant ok;
                    QMetaObject::invokeMethod(w, "debugRecord", Q_RETURN_ARG(QVariant, ok), Q_ARG(QVariant, 4), Q_ARG(QVariant, qEnvironmentVariable("NOTCH_RECORD_SOURCE", QStringLiteral("camera")))); // camera | screen
                    fprintf(stderr, "record-test started: %d\n", ok.toBool());
                });
                return QTimer::singleShot(60000, &app, [w, &app, path] { fputs("record-test: timed out\n", stderr); w->grabWindow().save(path); app.exit(2); });
            }
            if (page == QLatin1String("camera-record")) { // the Camera page on its screen recorder
                w->setProperty("cameraSection", QStringLiteral("record"));
                w->setProperty("page", QStringLiteral("camera"));
                return QTimer::singleShot(qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") > 0 ? qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") : 2500, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
            }
            if (page.startsWith(QLatin1String("settings-"))) { // a Settings section: settings-ai | settings-files ...
                w->setProperty("settingsCategory", page.mid(9));
                w->setProperty("page", QStringLiteral("settings"));
                return QTimer::singleShot(qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") > 0 ? qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") : 1500, &app, [w, &app, path] {
                    if (qEnvironmentVariableIsSet("NOTCH_SHOT_BOTTOM")) // wheel to the end of the section, to see that all of it can be reached
                        for (int n = 0; n < 400; ++n) {
                            QWheelEvent ev(QPointF(520, 300), w->mapToGlobal(QPointF(520, 300)), {}, QPoint(0, -120), Qt::NoButton, Qt::NoModifier, Qt::NoScrollPhase, false);
                            QCoreApplication::sendEvent(w, &ev);
                        }
                    if (qEnvironmentVariableIsSet("NOTCH_SHOT_SCROLL")) { // NOTCH_SHOT_SCROLL=<pixels>: the section scrolled down that far
                        QVariant settings;
                        QMetaObject::invokeMethod(w, "settingsPage", Q_RETURN_ARG(QVariant, settings));
                        if (auto *page = settings.value<QObject *>())
                            QMetaObject::invokeMethod(page, "scrollTo", Q_ARG(QVariant, qEnvironmentVariableIntValue("NOTCH_SHOT_SCROLL")));
                    }
                    QTimer::singleShot(qEnvironmentVariableIsSet("NOTCH_SHOT_BOTTOM") ? 1500 : qEnvironmentVariableIsSet("NOTCH_SHOT_SCROLL") ? 1000 : 300, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
                });
            }
            w->setProperty("page", page.startsWith(QLatin1String("timer")) ? QStringLiteral("timer") : page);
            QTimer::singleShot(qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") > 0 ? qEnvironmentVariableIntValue("NOTCH_SHOT_DELAY") : 1500, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
        });
    }
    // `notch --shot-search file.png [text]`: the search open with that text typed in, the same way.
    if (const int i = app.arguments().indexOf(QStringLiteral("--shot-search")); i >= 0 && i + 1 < app.arguments().size()) {
        const QString path = app.arguments().at(i + 1);
        const QString text = i + 2 < app.arguments().size() && !app.arguments().at(i + 2).startsWith(QLatin1String("--")) ? app.arguments().at(i + 2) : QString();
        QTimer::singleShot(1500, &app, [&windows, &app, path, text] {
            QQuickWindow *w = windows.isEmpty() ? nullptr : windows.constBegin().value();
            if (!w)
                return app.quit();
            QMetaObject::invokeMethod(w, "debugSearch", Q_ARG(QVariant, text));
            QTimer::singleShot(1500, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
        });
    }
    // `notch --shot-settings file.png [section]`: the open Settings page, the same way.
    if (const int i = app.arguments().indexOf(QStringLiteral("--shot-settings")); i >= 0 && i + 1 < app.arguments().size()) {
        const QString path = app.arguments().at(i + 1);
        const QString section = i + 2 < app.arguments().size() && !app.arguments().at(i + 2).startsWith(QLatin1String("--")) ? app.arguments().at(i + 2) : QString();
        QTimer::singleShot(1200, &app, [&windows, &app, path, section] {
            QQuickWindow *w = windows.isEmpty() ? nullptr : windows.constBegin().value();
            if (!w)
                return app.quit();
            w->setProperty("pinned", true);
            w->setProperty("page", QStringLiteral("settings"));
            if (!section.isEmpty())
                QMetaObject::invokeMethod(w, "debugSettings", Q_ARG(QVariant, section));
            QTimer::singleShot(1500, &app, [w, &app, path] { w->grabWindow().save(path); app.quit(); });
        });
    }
    // `notch --ui-check`: open every page (and every Settings section) in turn, let it settle, and ask the window whether the layout holds
    // (Main.qml uiCheck). Prints one line per page; exits 1 if a page has a problem or QML complained. Run it with a throwaway
    // XDG_CONFIG_HOME / XDG_DATA_HOME, as the ctest entry does.
    if (app.arguments().contains(QStringLiteral("--ui-check"))) {
        struct Step { QString label, page, section; };
        auto steps = std::make_shared<QList<Step>>();
        for (const QString &pg : {QStringLiteral("shelf"), QStringLiteral("timer"), QStringLiteral("tasks"), QStringLiteral("color"), QStringLiteral("clipboard"), QStringLiteral("audio"), QStringLiteral("docs"), QStringLiteral("dev")})
            steps->append({pg, pg, QString()});
        steps->append({QStringLiteral("note"), QStringLiteral("note"), QString()});
        steps->append({QStringLiteral("shelf (after note)"), QStringLiteral("shelf"), QString()}); // a page that was open must let go of its room
        for (const QString &sec : {QStringLiteral("general"), QStringLiteral("appearance"), QStringLiteral("panel"), QStringLiteral("dock"), QStringLiteral("alerts"),
                                   QStringLiteral("files"), QStringLiteral("sharing"), QStringLiteral("ai"), QStringLiteral("languages"), QStringLiteral("wellbeing"), QStringLiteral("about")})
            steps->append({QStringLiteral("settings/") + sec, QStringLiteral("settings"), sec});
        steps->append({QStringLiteral("dev/agent"), QStringLiteral("dev"), QStringLiteral("agent")});
        steps->append({QStringLiteral("dev/agent-config"), QStringLiteral("dev"), QStringLiteral("agent-config")});
        auto index = std::make_shared<int>(-1);
        auto failed = std::make_shared<int>(0);
        auto next = std::make_shared<std::function<void()>>();
        *next = [&windows, &app, steps, index, failed, next] {
            QQuickWindow *w = windows.isEmpty() ? nullptr : windows.constBegin().value();
            if (!w) {
                fputs("ui-check: no window\n", stderr);
                return app.exit(2);
            }
            if (*index >= 0) { // judge the page that has had time to settle
                const Step &st = steps->at(*index);
                QVariant ret;
                QMetaObject::invokeMethod(w, "uiCheck", Q_RETURN_ARG(QVariant, ret));
                QStringList problems;
                for (const QVariant &v : ret.value<QJSValue>().toVariant().toList())
                    problems << v.toString();
                problems << g_uiComplaints;
                g_uiComplaints.clear();
                problems.removeDuplicates();
                if (problems.isEmpty()) {
                    printf("ui-check  ok    %s\n", qPrintable(st.label));
                } else {
                    ++*failed;
                    printf("ui-check  FAIL  %s\n", qPrintable(st.label));
                    for (const QString &p : std::as_const(problems))
                        printf("            - %s\n", qPrintable(p));
                }
                fflush(stdout);
            }
            if (++*index >= steps->size()) {
                printf("ui-check: %d page(s) checked, %d with problems\n", int(steps->size()), *failed);
                return app.exit(*failed ? 1 : 0);
            }
            const Step &st = steps->at(*index);
            w->setProperty("pinned", true);
            w->setProperty("page", st.page);
            if (!st.section.isEmpty())
                QMetaObject::invokeMethod(w, st.page == QLatin1String("dev") ? "debugDev" : "debugSettings", Q_ARG(QVariant, st.section));
            QTimer::singleShot(1100, &app, *next);
        };
        QTimer::singleShot(2500, &app, *next);
    }
    engine.loadFromModule("Notch", "Tray");
    engine.loadFromModule("Notch", "PhoneWindow"); // the phone, in a window of its own (hidden until Camera → Phone → Show)
#ifdef Q_OS_WIN
    // On Windows the tray icon and its right-click menu are Qt's own QSystemTrayIcon with a QMenu: the menu of Qt.labs.platform did not open there. The
    // same entries as Tray.qml (which does not make an icon on Windows); the texts are made again each time the menu opens, so they say what is true.
    QSystemTrayIcon winTray(QIcon(QStringLiteral(":/qt/qml/Notch/src/qml/icons/notch.png")));
    QMenu winMenu;
    const auto trayTip = [&] {
        return gaming.strict() ? QStringLiteral("Olyzano Notch · gaming mode") : gaming.active() ? QStringLiteral("Olyzano Notch · hidden in full screen")
                                                                                              : QStringLiteral("Olyzano Notch · %1 %2").arg(controller.count()).arg(controller.count() == 1 ? QStringLiteral("file") : QStringLiteral("files"));
    };
    const auto openNotch = [&](const QString &page) {
        if (gaming.active())
            gaming.reveal(true);
        desktop.toggleFromTray(page);
    };
    QObject::connect(&winMenu, &QMenu::aboutToShow, &app, [&] {
        winMenu.clear();
        winMenu.addAction(gaming.enabled() ? QStringLiteral("Gaming mode: on (turn off)") : QStringLiteral("Gaming mode: off (turn on)"), &app, [&] { gaming.setEnabled(!gaming.enabled()); });
        QAction *show = winMenu.addAction(gaming.active() ? QStringLiteral("Show Olyzano Notch over this app") : QStringLiteral("Show / hide Olyzano Notch"), &app, [&] { openNotch(QString()); });
        show->setEnabled(!gaming.strict());
        winMenu.addAction(gaming.hideInFullScreen() ? QStringLiteral("Hide in full screen: on (turn off)") : QStringLiteral("Hide in full screen: off (turn on)"), &app,
                          [&] { gaming.setHideInFullScreen(!gaming.hideInFullScreen()); });
        winMenu.addAction(nearby.receiving() ? QStringLiteral("Stop receiving from nearby") : QStringLiteral("Receive from nearby (10 min)"), &app,
                          [&] { if (nearby.receiving()) nearby.stopReceiving(); else nearby.startReceiving(); });
        winMenu.addSeparator();
        const QList<QPair<QString, QString>> entries = {{QStringLiteral("Settings…"), QStringLiteral("settings")}, {QStringLiteral("Settings: General"), QStringLiteral("settings:general")},
                                                        {QStringLiteral("Settings: Appearance"), QStringLiteral("settings:appearance")}, {QStringLiteral("Settings: Panel"), QStringLiteral("settings:panel")}};
        for (const auto &entry : entries) {
            QAction *a = winMenu.addAction(entry.first, &app, [&, page = entry.second] { openNotch(page); });
            a->setEnabled(!gaming.strict());
        }
        winMenu.addSeparator();
        winMenu.addAction(QStringLiteral("Quit Olyzano Notch"), &app, &QCoreApplication::quit);
        winTray.setToolTip(trayTip());
    });
    QObject::connect(&winTray, &QSystemTrayIcon::activated, &app, [&](QSystemTrayIcon::ActivationReason reason) {
        if (reason == QSystemTrayIcon::Context)
            return; // the menu opens by itself
        if ((reason == QSystemTrayIcon::Trigger || reason == QSystemTrayIcon::DoubleClick) && !gaming.strict())
            openNotch(QString());
    });
    winTray.setContextMenu(&winMenu);
    winTray.setToolTip(trayTip());
    winTray.show();
#endif
    const int rc = app.exec();
    qDeleteAll(windows); // before the engine and controller they bind to
    qDeleteAll(docks);
    qDeleteAll(bars);
    return rc;
}
