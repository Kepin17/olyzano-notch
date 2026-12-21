#pragma once

#include <QList>
#include <QString>
#include <QStringList>

// PDF work done inside the program, so the PDF tools need nothing installed (on Windows nobody has poppler or ghostscript):
//  - reading (page count, password state, pages as pictures, text) with Qt PDF, which is Google's pdfium and comes with Qt;
//  - writing (merge, split, pick pages, lock with a password, unlock) with the qpdf library (Apache 2.0).
// Each part is there only when the build found it (NOTCH_HAVE_QTPDF, NOTCH_HAVE_QPDF); DocTools asks canRead() / canWrite() and
// falls back to the external programs otherwise, so a build without them behaves as before.
// Every function is blocking (run it on a worker thread) and returns "" on success, else a reason for the person.
namespace PdfEngine {

bool canRead();
bool canWrite();

// "ok" | "protected" (needs a password) | "damaged"
QString status(const QString &pdf);
int pageCount(const QString &pdf); // -1 when unreadable
// Pages first..last (1-based, inclusive; last = -1 for the end) as PNG or JPG at `dpi`, written as <prefix>-<n>.<ext> with n padded to the
// width of the page count, so the names sort in page order. The paths go to *written.
QString renderPages(const QString &pdf, int dpi, const QString &format, const QString &prefix, int first, int last, QStringList *written);
// One page (1-based) as a PNG file at `path`.
QString renderPage(const QString &pdf, int page, int dpi, const QString &path);
// The text of pages first..last (1-based, inclusive; last = -1 for the end), pages separated by a form feed like pdftotext.
QString text(const QString &pdf, int first, int last, QString *out);

QString merge(const QStringList &pdfs, const QString &out);
QString extract(const QString &pdf, const QList<int> &pages, const QString &out); // pages 1-based, in the order given
QString split(const QString &pdf, const QString &outDir, const QString &baseName, QStringList *written); // "<base> - page N.pdf"
// Written again losslessly with compressed object streams (what is left when ghostscript, which can also shrink pictures, is not there).
QString compressLossless(const QString &pdf, const QString &out);
// AES-256. The permissions are what the owner password guards.
QString lock(const QString &pdf, const QString &out, const QString &userPassword, const QString &ownerPassword,
             bool allowPrint, bool allowCopy, bool allowChange);
// *wrongPassword is set when that was the reason.
QString unlock(const QString &pdf, const QString &out, const QString &password, bool *wrongPassword);

} // namespace PdfEngine
