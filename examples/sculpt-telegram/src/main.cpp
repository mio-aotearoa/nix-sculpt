#include "main_window.h"

#include <QApplication>
#include <QtGlobal>
#include <td/telegram/td_json_client.h>

#include <cstdio>
#include <cstring>

int main(int argc, char *argv[]) {
  for (int i = 1; i < argc; ++i) {
    if (std::strcmp(argv[i], "--version") == 0) {
      int client_id = td_create_client_id();
      std::printf("sculpt_telegram 0.1.0 (Qt %s + TDLib client_id=%d on Sculpt OS)\n",
                  qVersion(), client_id);
      return 0;
    }
  }

  QApplication app(argc, argv);
  app.setApplicationName("Sculpt Telegram");
  app.setApplicationVersion("0.1.0");

  MainWindow win;
  win.show();
  return app.exec();
}
