#include "services/PdfEngine.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QPainter>
#include <QTemporaryDir>

#ifdef NOTCH_HAVE_QTPDF
#include <QPdfDocument>
#include <QPdfSelection>
#endif
#ifdef NOTCH_HAVE_QPDF
#include <qpdf/QPDF.hh>
#include <qpdf/QPDFExc.hh>
#include <qpdf/QPDFJob.hh>
#include <qpdf/QPDFPageDocumentHelper.hh>
#include <qpdf/QPDFWriter.hh>
#include <exception>
#include <string>
#include <vector>
#endif

namespace PdfEngine {

bool canRead()
{
#ifdef NOTCH_HAVE_QTPDF
    return true;
#else
    return false;
#endif
}

bool canWrite()
{
#ifdef NOTCH_HAVE_QPDF
    return true;
#else
    return false;
#endif
}

#ifdef NOTCH_HAVE_QPDF
namespace {
std::string local(const QString &path) { return QFile::encodeName(QDir::toNativeSeparators(path)).toStdString(); }

// Runs a qpdf job from command-line style arguments, inside this program (passwords never reach a real command line).
// "" on success (warnings included: qpdf still wrote a good file); *passwordProblem when the input's password was the trouble.
QString runJob(const std::vector<std::string> &args, bool *passwordProblem = nullptr)
{
    std::vector<const char *> argv{"qpdf"};
    for (const std::string &a : args)
        argv.push_back(a.c_str());
    argv.push_back(nullptr);
    try {
        QPDFJob job;
        job.setMessagePrefix("notch");
        job.initializeFromArgv(argv.data());
        job.run();
        const int code = job.getExitCode();
        return code == QPDFJob::EXIT_ERROR ? QStringLiteral("the PDF could not be written") : QString();
    } catch (const QPDFExc &e) {
        if (e.getErrorCode() == qpdf_e_password) {
            if (passwordProblem)
                *passwordProblem = true;
            return QStringLiteral("the password did not work");
        }
        return QStringLiteral("cannot read the PDF (%1)").arg(QString::fromStdString(e.getMessageDetail()));
    } catch (const std::exception &e) {
        return QStringLiteral("the PDF could not be written (%1)").arg(QString::fromLocal8Bit(e.what()));
    }
}
} // namespace
#endif

QString status(const QString &pdf)
{
#ifdef NOTCH_HAVE_QPDF
    try {
        QPDF q;
        q.setSuppressWarnings(true);
        q.processFile(local(pdf).c_str());
        return QStringLiteral("ok");
    } catch (const QPDFExc &e) {
        return e.getErrorCode() == qpdf_e_password ? QStringLiteral("protected") : QStringLiteral("damaged");
    } catch (const std::exception &) {
        return QStringLiteral("damaged");
    }
#elif defined(NOTCH_HAVE_QTPDF)
    QPdfDocument doc;
    const auto err = doc.load(pdf);
    if (err == QPdfDocument::Error::None)
        return QStringLiteral("ok");
    return err == QPdfDocument::Error::IncorrectPassword ? QStringLiteral("protected") : QStringLiteral("damaged");
#else
    Q_UNUSED(pdf)
    return QStringLiteral("damaged");
#endif
}

int pageCount(const QString &pdf)
{
#ifdef NOTCH_HAVE_QTPDF
    QPdfDocument doc;
    if (doc.load(pdf) != QPdfDocument::Error::None)
        return -1;
    return doc.pageCount();
#elif defined(NOTCH_HAVE_QPDF)
    try {
        QPDF q;
        q.setSuppressWarnings(true);
        q.processFile(local(pdf).c_str());
        return int(QPDFPageDocumentHelper(q).getAllPages().size());
    } catch (const std::exception &) {
        return -1;
    }
#else
    Q_UNUSED(pdf)
    return -1;
#endif
}

QString renderPages(const QString &pdf, int dpi, const QString &format, const QString &prefix, int first, int last, QStringList *written)
{
#ifdef NOTCH_HAVE_QTPDF
    QPdfDocument doc;
    if (const auto err = doc.load(pdf); err != QPdfDocument::Error::None)
        return err == QPdfDocument::Error::IncorrectPassword ? QStringLiteral("this PDF is protected with a password")
                                                              : QStringLiteral("cannot read the PDF (damaged or protected with a password)");
    const int count = doc.pageCount();
    if (count < 1)
        return QStringLiteral("no pages were rendered");
    first = qBound(1, first, count);
    last = last < 1 ? count : qBound(first, last, count);
    const int width = QString::number(count).size();
    const bool jpg = format == QLatin1String("jpg") || format == QLatin1String("jpeg");
    for (int p = first; p <= last; ++p) {
        const QSizeF points = doc.pagePointSize(p - 1);
        // a page larger than a poster is drawn smaller, so one page cannot take gigabytes
        const qreal scale = qMin(qreal(dpi) / 72.0, 12000.0 / qMax<qreal>(1, qMax(points.width(), points.height())));
        const QSize size = (points * scale).toSize().expandedTo(QSize(1, 1));
        QImage image = doc.render(p - 1, size);
        if (image.isNull())
            return QStringLiteral("page %1 could not be drawn").arg(p);
        { // pdfium leaves the paper transparent: put it on white, as a PDF viewer shows it
            QImage flat(image.size(), QImage::Format_RGB32);
            flat.fill(Qt::white);
            QPainter(&flat).drawImage(0, 0, image);
            image = flat;
        }
        const QString path = QStringLiteral("%1-%2.%3").arg(prefix).arg(p, width, 10, QLatin1Char('0')).arg(jpg ? QStringLiteral("jpg") : QStringLiteral("png"));
        if (!image.save(path, jpg ? "JPG" : "PNG", jpg ? 90 : -1))
            return QStringLiteral("cannot write %1").arg(QFileInfo(path).fileName());
        if (written)
            *written << path;
    }
    return {};
#else
    Q_UNUSED(pdf) Q_UNUSED(dpi) Q_UNUSED(format) Q_UNUSED(prefix) Q_UNUSED(first) Q_UNUSED(last) Q_UNUSED(written)
    return QStringLiteral("Qt PDF is not part of this build");
#endif
}

QString renderPage(const QString &pdf, int page, int dpi, const QString &path)
{
    QTemporaryDir tmp;
    if (!tmp.isValid())
        return QStringLiteral("cannot make a work folder");
    QStringList made;
    if (const QString err = renderPages(pdf, dpi, QStringLiteral("png"), tmp.filePath(QStringLiteral("p")), page, page, &made); !err.isEmpty())
        return err;
    if (made.isEmpty())
        return QStringLiteral("page %1 could not be drawn").arg(page);
    QFile::remove(path);
    return QFile::rename(made.first(), path) || QFile::copy(made.first(), path) ? QString() : QStringLiteral("cannot write %1").arg(QFileInfo(path).fileName());
}

QString text(const QString &pdf, int first, int last, QString *out)
{
#ifdef NOTCH_HAVE_QTPDF
    QPdfDocument doc;
    if (doc.load(pdf) != QPdfDocument::Error::None)
        return QStringLiteral("cannot read the PDF (damaged or protected with a password)");
    const int count = doc.pageCount();
    first = qBound(1, first, qMax(1, count));
    last = last < 1 ? count : qBound(first, last, count);
    QStringList pages;
    for (int p = first; p <= last; ++p)
        pages << doc.getAllText(p - 1).text();
    *out = pages.join(QLatin1Char('\f'));
    return {};
#else
    Q_UNUSED(pdf) Q_UNUSED(first) Q_UNUSED(last) Q_UNUSED(out)
    return QStringLiteral("Qt PDF is not part of this build");
#endif
}

QString merge(const QStringList &pdfs, const QString &out)
{
#ifdef NOTCH_HAVE_QPDF
    std::vector<std::string> args{"--empty", "--pages"};
    for (const QString &p : pdfs)
        args.push_back(local(p));
    args.push_back("--");
    args.push_back(local(out));
    return runJob(args);
#else
    Q_UNUSED(pdfs) Q_UNUSED(out)
    return QStringLiteral("qpdf is not part of this build");
#endif
}

QString extract(const QString &pdf, const QList<int> &pages, const QString &out)
{
#ifdef NOTCH_HAVE_QPDF
    QStringList range;
    for (int p : pages)
        range << QString::number(p);
    return runJob({local(pdf), "--pages", ".", range.join(QLatin1Char(',')).toStdString(), "--", local(out)});
#else
    Q_UNUSED(pdf) Q_UNUSED(pages) Q_UNUSED(out)
    return QStringLiteral("qpdf is not part of this build");
#endif
}

QString split(const QString &pdf, const QString &outDir, const QString &baseName, QStringList *written)
{
#ifdef NOTCH_HAVE_QPDF
    try {
        QPDF in;
        in.setSuppressWarnings(true);
        in.processFile(local(pdf).c_str());
        const std::vector<QPDFPageObjectHelper> pages = QPDFPageDocumentHelper(in).getAllPages();
        for (size_t i = 0; i < pages.size(); ++i) {
            const QString path = outDir + u'/' + baseName + QStringLiteral(" - page %1.pdf").arg(i + 1);
            QPDF one;
            one.emptyPDF();
            QPDFPageDocumentHelper(one).addPage(pages[i], false);
            QPDFWriter w(one, local(path).c_str());
            w.write();
            if (written)
                *written << path;
        }
        return {};
    } catch (const QPDFExc &e) {
        return e.getErrorCode() == qpdf_e_password ? QStringLiteral("this PDF is protected with a password: unlock it first")
                                                   : QStringLiteral("cannot read the PDF (%1)").arg(QString::fromStdString(e.getMessageDetail()));
    } catch (const std::exception &e) {
        return QStringLiteral("the PDF could not be split (%1)").arg(QString::fromLocal8Bit(e.what()));
    }
#else
    Q_UNUSED(pdf) Q_UNUSED(outDir) Q_UNUSED(baseName) Q_UNUSED(written)
    return QStringLiteral("qpdf is not part of this build");
#endif
}

QString compressLossless(const QString &pdf, const QString &out)
{
#ifdef NOTCH_HAVE_QPDF
    return runJob({local(pdf), "--object-streams=generate", "--compress-streams=y", "--recompress-flate", "--compression-level=9", local(out)});
#else
    Q_UNUSED(pdf) Q_UNUSED(out)
    return QStringLiteral("qpdf is not part of this build");
#endif
}

QString lock(const QString &pdf, const QString &out, const QString &userPassword, const QString &ownerPassword,
             bool allowPrint, bool allowCopy, bool allowChange)
{
#ifdef NOTCH_HAVE_QPDF
    return runJob({local(pdf), "--encrypt", userPassword.toStdString(), ownerPassword.toStdString(), "256",
                   allowPrint ? "--print=full" : "--print=none", allowCopy ? "--extract=y" : "--extract=n",
                   allowChange ? "--modify=all" : "--modify=none", "--", local(out)});
#else
    Q_UNUSED(pdf) Q_UNUSED(out) Q_UNUSED(userPassword) Q_UNUSED(ownerPassword) Q_UNUSED(allowPrint) Q_UNUSED(allowCopy) Q_UNUSED(allowChange)
    return QStringLiteral("qpdf is not part of this build");
#endif
}

QString unlock(const QString &pdf, const QString &out, const QString &password, bool *wrongPassword)
{
#ifdef NOTCH_HAVE_QPDF
    return runJob({"--password=" + password.toStdString(), "--decrypt", local(pdf), local(out)}, wrongPassword);
#else
    Q_UNUSED(pdf) Q_UNUSED(out) Q_UNUSED(password) Q_UNUSED(wrongPassword)
    return QStringLiteral("qpdf is not part of this build");
#endif
}

} // namespace PdfEngine
