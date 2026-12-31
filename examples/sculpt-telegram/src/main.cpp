#include "main_window.h"

#include <QApplication>

int main(int argc, char *argv[]) {
  QApplication app(argc, argv);
  app.setApplicationName("Sculpt Telegram");
  app.setApplicationVersion("0.1.0");

  MainWindow win;
  win.show();
  return app.exec();
}
