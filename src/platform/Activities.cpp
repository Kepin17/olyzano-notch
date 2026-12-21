#include "platform/ChildLife.h"
#include "platform/NotchPaths.h"
#include "platform/Activities.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSocketNotifier>
#include <QStandardPaths>
#ifdef Q_OS_LINUX
#include <sys/inotify.h>
#include <unistd.h>
#endif
#include "platform/WidgetModel.h"
#ifdef Q_OS_WIN
#include "platform/WinPrivacy.h"
#endif

static QString configPath()
{
    return NotchPaths::conf(QStringLiteral("activities"));
}

// What browsers name a file while they're still writing it.
static bool isPartial(const QString &name)
{
    return name.endsWith(QLatin1String(".part")) || name.endsWith(QLatin1String(".crdownload"))
           || name.endsWith(QLatin1String(".opdownload"));
}

Activities::Activities(QObject *parent)
    : QObject(parent), m_settings(configPath(), QSettings::IniFormat)
{
    m_end.setSingleShot(true);
    connect(&m_end, &QTimer::timeout, this, &Activities::onCountdownEnd);

    m_downloadDir = QStandardPaths::writableLocation(QStandardPaths::DownloadLocation);
    if (QFileInfo(m_downloadDir).isDir())
        m_watcher.addPath(m_downloadDir);
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, &Activities::scanDownloads);
    m_downloadPoll.setInterval(1000);
    connect(&m_downloadPoll, &QTimer::timeout, this, &Activities::scanDownloads);
    scanDownloads();

    m_privacyPoll.setInterval(5000); // a mute toggled from the notch re-reads at once (toggleMicMute)
    connect(&m_privacyPoll, &QTimer::timeout, this, &Activities::pollPrivacy);
    connect(&m_pactl, &QProcess::readyReadStandardOutput, this, [this] { m_pactlOut += m_pactl.readAllStandardOutput(); });
    connect(&m_pactl, &QProcess::finished, this, &Activities::readMicOutputs);
    connect(&m_micTap, &QProcess::readyReadStandardOutput, this, &Activities::onMicTap);
#if defined(Q_OS_LINUX) || defined(Q_OS_WIN)
    m_privacyPoll.start(); // the microphone's mute state is also shown by the idle clock
#endif
#ifdef Q_OS_LINUX
    startPrivacyWatch();
#endif
#ifdef Q_OS_WIN
    m_discordPoll.setInterval(3000);
    connect(&m_discordPoll, &QTimer::timeout, this, &Activities::pollDiscord);
    m_discordPoll.start();
#endif
#ifdef NOTCH_DISCORD_RPC
    connect(&m_rpc, &DiscordRpc::changed, this, &Activities::discordChanged);
    m_rpc.setEnabled(discordRpc());
#endif
}

void Activities::setDiscordRpc(bool on)
{
    store(QStringLiteral("discordRpc"), on);
#ifdef NOTCH_DISCORD_RPC
    m_rpc.setEnabled(on);
#endif
}

// Discord's call state from its audio session on the microphone (see WinAudioSessions).
void Activities::pollDiscord()
{
#ifdef Q_OS_WIN
    const DiscordAudio audio = m_sessions.read();
    const bool active = audio.captureActive;
    const CallState before = m_call.state;
    m_call.update(active, audio.capturePeak);
    m_discordPoll.setInterval(active ? 120 : 3000); // quick while a call can be followed, lazy otherwise
    if (m_call.state != before)
        emit discordChanged();
#endif
}

void Activities::store(const QString &key, const QVariant &value)
{
    if (m_settings.value(key) == value)
        return;
    m_settings.setValue(key, value);
    emit settingsChanged();
}

void Activities::setShowDownloads(bool on)
{
    store(QStringLiteral("downloads"), on);
    scanDownloads();
}

void Activities::setPrivacyIndicators(bool on)
{
    store(QStringLiteral("privacy"), on);
    if (!on && !m_camera.isEmpty()) {
        m_camera.clear();
        emit privacyChanged();
    }
    pollPrivacy();
}

void Activities::setIdleClock(bool on)
{
    store(QStringLiteral("idleClock"), on);
}

QPointF Activities::widgetPos(const QString &screen, qreal screenW, qreal screenH) const
{
    const QString key = QStringLiteral("widget/") + screen;
    if (!m_settings.contains(key + QStringLiteral("/x")))
        return WidgetModel::defaultAnchor({screenW, screenH});
    return {m_settings.value(key + QStringLiteral("/x")).toDouble(), m_settings.value(key + QStringLiteral("/y")).toDouble()};
}

void Activities::setWidgetPos(const QString &screen, qreal x, qreal y)
{
    const QString key = QStringLiteral("widget/") + screen;
    m_settings.setValue(key + QStringLiteral("/x"), qRound(x));
    m_settings.setValue(key + QStringLiteral("/y"), qRound(y));
    emit settingsChanged();
}

void Activities::resetWidgetPos()
{
    m_settings.remove(QStringLiteral("widget"));
    emit settingsChanged();
    emit widgetReset();
}

QString Activities::eqStyle() const
{
    const QString style = m_settings.value(QStringLiteral("eqStyle"), QStringLiteral("bars")).toString();
    return QStringList{"bars", "thin", "dots", "wave", "pulse", "off"}.contains(style) ? style : QStringLiteral("bars");
}

void Activities::setEqStyle(const QString &style)
{
    store(QStringLiteral("eqStyle"), style);
}

QString Activities::capsuleMode() const
{
#ifdef Q_OS_WIN
    const QString fallback = QStringLiteral("capsule"); // the island is on by default on Windows; the toggle in Settings turns it off
#else
    const QString fallback = QStringLiteral("hidden");
#endif
    const QString mode = m_settings.value(QStringLiteral("capsuleMode"), fallback).toString();
    return mode == QLatin1String("capsule") || mode == QLatin1String("open") || mode == QLatin1String("widget") ? mode : QStringLiteral("hidden");
}

void Activities::setCapsuleMode(const QString &mode)
{
    store(QStringLiteral("capsuleMode"), mode == QLatin1String("capsule") || mode == QLatin1String("open") || mode == QLatin1String("widget") ? mode : QStringLiteral("hidden"));
}

void Activities::toggleMicMute()
{
#ifdef Q_OS_WIN
    WinPrivacy::toggleMicMute();
    pollPrivacy();
#else
    QProcess::startDetached(QStringLiteral("pactl"), {QStringLiteral("set-source-mute"), QStringLiteral("@DEFAULT_SOURCE@"),
                                                      QStringLiteral("toggle")});
    QTimer::singleShot(300, this, &Activities::pollPrivacy);
#endif
}

void Activities::setPhoneAlerts(bool on)
{
    store(QStringLiteral("phone"), on);
}

void Activities::setFocusMinutes(int minutes)
{
    store(QStringLiteral("focus"), qBound(1, minutes, 180));
}

void Activities::setBreakMinutes(int minutes)
{
    store(QStringLiteral("break"), qBound(1, minutes, 60));
}

// ---- Timer ----

qint64 Activities::timerMs() const
{
    if (m_kind.isEmpty())
        return 0;
    if (!m_running)
        return m_baseMs;
    if (m_kind == QLatin1String("stopwatch"))
        return m_baseMs + m_since.elapsed();
    return qMax<qint64>(0, m_baseMs - m_since.elapsed());
}

void Activities::startCountdown(qint64 ms, const QString &label)
{
    m_totalMs = ms;
    m_baseMs = ms;
    m_label = label;
    m_running = true;
    m_since.start();
    m_end.start(int(ms));
    emit timerChanged();
}

void Activities::startTimer(int seconds, const QString &label)
{
    if (seconds <= 0)
        return;
    m_kind = QStringLiteral("timer");
    m_round = 0;
    startCountdown(qint64(seconds) * 1000, label.isEmpty() ? QStringLiteral("Timer") : label);
}

void Activities::startStopwatch()
{
    m_end.stop();
    m_kind = QStringLiteral("stopwatch");
    m_label = QStringLiteral("Stopwatch");
    m_totalMs = 0;
    m_baseMs = 0;
    m_round = 0;
    m_running = true;
    m_since.start();
    emit timerChanged();
}

void Activities::startPomodoro()
{
    m_kind = QStringLiteral("pomodoro");
    m_breakPhase = false;
    m_round = 1;
    startCountdown(qint64(focusMinutes()) * 60000, QStringLiteral("Focus"));
}

void Activities::pause()
{
    if (m_kind.isEmpty() || !m_running)
        return;
    m_baseMs = timerMs();
    m_running = false;
    m_end.stop();
    emit timerChanged();
}

void Activities::resume()
{
    if (m_kind.isEmpty() || m_running)
        return;
    m_running = true;
    m_since.start();
    if (m_kind != QLatin1String("stopwatch"))
        m_end.start(int(m_baseMs));
    emit timerChanged();
}

void Activities::stop()
{
    m_end.stop();
    m_kind.clear();
    m_label.clear();
    m_running = false;
    m_totalMs = m_baseMs = 0;
    m_round = 0;
    emit timerChanged();
}

void Activities::addMinute()
{
    if (m_kind.isEmpty() || m_kind == QLatin1String("stopwatch"))
        return;
    m_baseMs = timerMs() + 60000;
    m_totalMs += 60000;
    if (m_running) {
        m_since.start();
        m_end.start(int(m_baseMs));
    }
    emit timerChanged();
}

void Activities::onCountdownEnd()
{
    if (m_kind == QLatin1String("pomodoro")) {
        // Focus and break follow each other until stopped.
        if (!m_breakPhase) {
            m_breakPhase = true;
            emit timerFinished(QStringLiteral("Time for a break"),
                               QStringLiteral("Round %1 done · %2 min break").arg(m_round).arg(breakMinutes()));
            startCountdown(qint64(breakMinutes()) * 60000, QStringLiteral("Break"));
        } else {
            m_breakPhase = false;
            ++m_round;
            emit timerFinished(QStringLiteral("Back to focus"), QStringLiteral("Round %1").arg(m_round));
            startCountdown(qint64(focusMinutes()) * 60000, QStringLiteral("Focus"));
        }
        return;
    }
    const QString label = m_label;
    const qint64 total = m_totalMs;
    stop();
    emit timerFinished(QStringLiteral("Time's up"), label == QLatin1String("Timer")
                                                        ? QStringLiteral("%1 min timer").arg(qMax<qint64>(1, total / 60000))
                                                        : label);
}

// ---- Downloads ----

void Activities::scanDownloads()
{
    QVariantList list;
    QHash<QString, Download> seen;
    if (showDownloads() && !m_downloadDir.isEmpty()) {
        const qint64 now = QDateTime::currentMSecsSinceEpoch();
        const QFileInfoList files = QDir(m_downloadDir).entryInfoList(QDir::Files | QDir::Hidden, QDir::Time);
        for (const QFileInfo &f : files) {
            if (!isPartial(f.fileName()))
                continue;
            // Leftovers of a cancelled or crashed download stop growing: leave them out.
            if (now - f.lastModified().toMSecsSinceEpoch() > 30000)
                continue;
            Download d = m_downloads.value(f.absoluteFilePath());
            if (d.at > 0 && now > d.at) {
                const double instant = double(f.size() - d.bytes) * 1000.0 / double(now - d.at);
                d.speed = d.speed > 0 ? d.speed * 0.6 + instant * 0.4 : instant; // smoothed
            }
            d.bytes = f.size();
            d.at = now;
            seen.insert(f.absoluteFilePath(), d);
            QString name = f.fileName();
            name.chop(name.size() - name.lastIndexOf(u'.')); // drop .part / .crdownload
            list << QVariantMap{{QStringLiteral("name"), name},
                                {QStringLiteral("bytes"), d.bytes},
                                {QStringLiteral("speed"), qMax(0.0, d.speed)}};
        }
    }
    m_downloads = seen;
    // The folder only reports new and removed files; growing ones are polled.
    if (seen.isEmpty())
        m_downloadPoll.stop();
    else if (!m_downloadPoll.isActive())
        m_downloadPoll.start();
    if (list != m_downloadList) {
        m_downloadList = list;
        emit downloadsChanged();
    }
}

// ---- Microphone and camera ----

void Activities::pollPrivacy()
{
#ifdef Q_OS_WIN
    // Both from what Windows records for its own taskbar icon (WinPrivacy), so no audio API is polled for apps.
    const QStringList camera = privacyIndicators() ? WinPrivacy::appsUsing(L"webcam") : QStringList();
    const QStringList mic = WinPrivacy::appsUsing(L"microphone");
    const int muted = WinPrivacy::micMuted();
    if (camera != m_camera || mic != m_mic || muted != m_micMuted) {
        m_camera = camera;
        m_mic = mic;
        m_micMuted = muted;
        emit privacyChanged();
    }
#endif
#ifdef Q_OS_LINUX
    pollCamera();
    pollMic();
#endif
}

void Activities::pollCamera()
{
#ifdef Q_OS_LINUX
    // Camera: a process holding /dev/video* open. Only looked for when there is a camera device.
    QStringList camera;
    if (privacyIndicators() && !QDir(QStringLiteral("/dev")).entryList({QStringLiteral("video*")}, QDir::System).isEmpty()) {
        const QString self = QString::number(QCoreApplication::applicationPid());
        const QStringList pids = QDir(QStringLiteral("/proc")).entryList(QDir::Dirs | QDir::NoDotAndDotDot);
        for (const QString &pid : pids) {
            if (pid == self || !pid.at(0).isDigit())
                continue;
            const QString fdDir = QStringLiteral("/proc/") + pid + QStringLiteral("/fd");
            const QStringList fds = QDir(fdDir).entryList(QDir::System | QDir::NoDotAndDotDot);
            for (const QString &fd : fds) {
                if (!QFileInfo(fdDir + u'/' + fd).symLinkTarget().startsWith(QLatin1String("/dev/video")))
                    continue;
                QFile comm(QStringLiteral("/proc/") + pid + QStringLiteral("/comm"));
                const QString name = comm.open(QIODevice::ReadOnly) ? QString::fromUtf8(comm.readAll()).trimmed() : pid;
                if (!camera.contains(name))
                    camera << name;
                break;
            }
        }
    }
    if (camera != m_camera) {
        m_camera = camera;
        emit privacyChanged();
    }

#endif
}

void Activities::pollMic()
{
#ifdef Q_OS_LINUX
    // Microphone: recording streams, minus those recording a monitor (what's playing, e.g. Notch's equalizer).
    if (m_pactl.state() == QProcess::NotRunning) {
        m_pactlOut.clear();
        m_pactl.start(QStringLiteral("sh"), {QStringLiteral("-c"),
                                             QStringLiteral("pactl -f json list sources && echo && pactl -f json list source-outputs"
                                                            " && echo && pactl get-source-mute @DEFAULT_SOURCE@")});
    }
#endif
}

// Linux: instead of reading every process's open files and running pactl every few seconds, wait to be told. The kernel reports each
// open and close of a /dev/video* device, and `pactl subscribe` prints a line whenever a recording stream or a source changes; each burst
// becomes one look. While both work the poll runs once a minute as a safety net; without them it stays at its 5 s.
void Activities::startPrivacyWatch()
{
#ifdef Q_OS_LINUX
    for (QTimer *t : {&m_cameraSettle, &m_micSettle}) {
        t->setSingleShot(true);
        t->setInterval(250);
    }
    connect(&m_cameraSettle, &QTimer::timeout, this, &Activities::pollCamera);
    connect(&m_micSettle, &QTimer::timeout, this, &Activities::pollMic);

    m_inotify = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (m_inotify >= 0) {
        inotify_add_watch(m_inotify, "/dev", IN_CREATE | IN_DELETE); // a camera plugged in or out (not opens: /dev/null is opened all the time)
        watchCameras();
        m_inotifyNotifier = new QSocketNotifier(m_inotify, QSocketNotifier::Read, this);
        connect(m_inotifyNotifier, &QSocketNotifier::activated, this, [this] {
            alignas(inotify_event) char buf[4096];
            bool devicesChanged = false;
            for (;;) {
                const ssize_t n = ::read(m_inotify, buf, sizeof buf);
                if (n <= 0)
                    break;
                for (ssize_t i = 0; i < n;) {
                    const auto *ev = reinterpret_cast<const inotify_event *>(buf + i);
                    if (ev->len > 0 && (ev->mask & (IN_CREATE | IN_DELETE)) && QByteArray(ev->name).startsWith("video"))
                        devicesChanged = true;
                    if (ev->mask & IN_IGNORED)
                        m_cameraWatches.remove(ev->wd);
                    i += ssize_t(sizeof(inotify_event)) + ev->len;
                }
            }
            if (devicesChanged)
                watchCameras();
            if (privacyIndicators() && !m_cameraSettle.isActive())
                m_cameraSettle.start();
        });
    }

    connect(&m_pactlSub, &QProcess::readyReadStandardOutput, this, [this] {
        const QByteArray out = m_pactlSub.readAllStandardOutput();
        // "Event 'new' on source-output #42", "Event 'change' on source #3" (mute), "Event 'change' on server" (default source)
        if ((out.contains("source-output") || out.contains(" on source ") || out.contains(" on server")) && !m_micSettle.isActive())
            m_micSettle.start();
    });
    connect(&m_pactlSub, &QProcess::started, this, [this] { m_privacyPoll.setInterval(m_inotify >= 0 ? 60000 : 5000); });
    connect(&m_pactlSub, &QProcess::finished, this, [this] { m_privacyPoll.setInterval(5000); }); // (the sound server went away: poll again)
    connect(&m_pactlSub, &QProcess::errorOccurred, this, [this](QProcess::ProcessError) { m_privacyPoll.setInterval(5000); });
    m_pactlSub.start(QStringLiteral("pactl"), {QStringLiteral("subscribe")});
#endif
}

void Activities::watchCameras()
{
#ifdef Q_OS_LINUX
    if (m_inotify < 0)
        return;
    const QStringList devices = QDir(QStringLiteral("/dev")).entryList({QStringLiteral("video*")}, QDir::System);
    for (const QString &d : devices) {
        const QString path = QStringLiteral("/dev/") + d;
        if (std::find(m_cameraWatches.cbegin(), m_cameraWatches.cend(), path) != m_cameraWatches.cend())
            continue;
        const int wd = inotify_add_watch(m_inotify, QFile::encodeName(path).constData(), IN_OPEN | IN_CLOSE);
        if (wd >= 0)
            m_cameraWatches.insert(wd, path);
    }
#endif
}

// m_pactl is destroyed after the members its "finished" slot reads, and QProcess waits for a running child when it goes (which
// runs that slot): cut the connections first, or the slot reads memory that is already freed (found with AddressSanitizer).
Activities::~Activities()
{
    m_pactl.disconnect(this);
    m_pactlSub.disconnect(this);
#ifdef Q_OS_LINUX
    if (m_pactlSub.state() != QProcess::NotRunning) {
        m_pactlSub.kill();
        m_pactlSub.waitForFinished(500);
    }
    if (m_inotify >= 0)
        ::close(m_inotify);
#endif
}

void Activities::readMicOutputs()
{
    // Lines: the sources (JSON), the recording streams (JSON), then "Mute: yes|no".
    QList<QByteArray> docs;
    int muted = -1;
    for (const QByteArray &line : m_pactlOut.split('\n')) {
        const QByteArray l = line.trimmed();
        if (l.startsWith('['))
            docs << l;
        else if (l.startsWith("Mute:"))
            muted = l.endsWith("yes") ? 1 : 0;
    }
    if (muted != m_micMuted) {
        m_micMuted = muted;
        emit privacyChanged();
    }
    if (docs.size() < 2)
        return; // no pactl, or one without JSON output
    QHash<int, bool> monitor;
    for (const QJsonValue &v : QJsonDocument::fromJson(docs.first()).array()) {
        const QJsonObject source = v.toObject();
        const QString name = source.value(QLatin1String("name")).toString();
        monitor.insert(source.value(QLatin1String("index")).toInt(), name.endsWith(QLatin1String(".monitor")));
    }
    QStringList mic;
    bool discordOpen = false; // a Discord recording stream that is not paused: Discord only holds one in a call
    for (const QJsonValue &v : QJsonDocument::fromJson(docs.last()).array()) {
        const QJsonObject stream = v.toObject();
        if (monitor.value(stream.value(QLatin1String("source")).toInt(), false))
            continue;
        const QJsonObject props = stream.value(QLatin1String("properties")).toObject();
        QString name = props.value(QLatin1String("application.name")).toString();
        if (name == QLatin1String("OlyzanoKaraoke") || name == QLatin1String("OlyzanoMicLevel") || name == QLatin1String("OlyzanoAssistant"))
            continue; // our own karaoke loop and level reader are not an app listening
        if (name.isEmpty())
            name = props.value(QLatin1String("application.process.binary")).toString();
        if (!name.isEmpty() && !mic.contains(name))
            mic << name;
        if (!stream.value(QLatin1String("corked")).toBool()
            && (name.contains(QLatin1String("discord"), Qt::CaseInsensitive)
                || props.value(QLatin1String("application.process.binary")).toString().contains(QLatin1String("discord"), Qt::CaseInsensitive)))
            discordOpen = true;
    }
    // No loudness is read here (that needs a recording stream of our own), so a call shows as "in call", not "talking".
    const CallState before = m_call.state;
    m_call.update(discordOpen, m_speaking ? 1 : 0);
    if (m_call.state != before)
        emit discordChanged();
    if (mic != m_mic) {
        m_mic = mic;
        emit privacyChanged();
    }
    syncMicTap();
}

// Linux: read the microphone only while an app already has it open and it is not muted, so a voice can light the icon.
void Activities::syncMicTap()
{
    const bool want = privacyIndicators() && !m_mic.isEmpty() && m_micMuted != 1;
    if (want && m_micTap.state() == QProcess::NotRunning) {
        m_voice.reset();   // a new reading starts with a new idea of how loud the room is
        m_tapRest.clear();
        ChildLife::dieWithParent(m_micTap);
    m_micTap.start(QStringLiteral("parec"), {QStringLiteral("--device=@DEFAULT_SOURCE@"), QStringLiteral("--raw"),
                                                 QStringLiteral("--format=s16le"), QStringLiteral("--rate=8000"),
                                                 QStringLiteral("--channels=1"), QStringLiteral("--latency-msec=60"),
                                                 QStringLiteral("--client-name=OlyzanoMicLevel")});
    } else if (!want && m_micTap.state() != QProcess::NotRunning) {
        m_micTap.kill();
        if (m_speaking) {
            m_speaking = false;
            emit micSpeakingChanged();
        }
    }
}

void Activities::onMicTap()
{
    QByteArray data = m_tapRest + m_micTap.readAllStandardOutput();
    m_tapRest = data.size() % 2 ? data.right(1) : QByteArray();
    if (data.size() % 2)
        data.chop(1);
    if (data.isEmpty())
        return;
    if (!m_voiceClock.isValid())
        m_voiceClock.start();
    m_voice.level = micSensitivity();
    const bool speaking = m_voice.update(VoiceModel::rms(data), m_voiceClock.elapsed());
    if (speaking != m_speaking) {
        m_speaking = speaking;
        emit micSpeakingChanged();
    }
    if (m_call.state != CallState::Off) { // a Discord call: "talking" follows the same voice
        const CallState before = m_call.state;
        m_call.update(true, speaking ? 1 : 0);
        if (m_call.state != before)
            emit discordChanged();
    }
}
