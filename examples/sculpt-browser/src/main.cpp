#include "browser_window.h"
#include "html_view.h"
#include "http_client.h"

#include <QApplication>
#include <QtGlobal>

#include <cstdio>
#include <cstring>

int main(int argc, char *argv[]) {
  HttpClient::initGlobal();

  QString initialUrl = QStringLiteral("about:home");
  for (int i = 1; i < argc; ++i) {
    if (std::strcmp(argv[i], "--version") == 0) {
      std::printf("sculpt_browser 0.1.0 (Qt %s + litehtml 0.10 + QuickJS-NG 0.18 + %s on Sculpt OS)\n",
                  qVersion(), HttpClient::curlVersionString().toUtf8().constData());
      HttpClient::cleanupGlobal();
      return 0;
    }
    if (std::strcmp(argv[i], "--self-test") == 0) {
      int rc = runBrowserSelfTest();
      HttpClient::cleanupGlobal();
      return rc;
    }
    if (argv[i][0] != '-') {
      initialUrl = QString::fromUtf8(argv[i]);
    }
  }

  QApplication app(argc, argv);
  app.setApplicationName(QStringLiteral("Sculpt Browser"));
  app.setApplicationVersion(QStringLiteral("0.1.0"));

  BrowserWindow win(initialUrl);
  win.show();
  int rc = app.exec();
  HttpClient::cleanupGlobal();
  return rc;
}
