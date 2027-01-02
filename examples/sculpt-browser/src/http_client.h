#pragma once

#include <QByteArray>
#include <QObject>
#include <QString>

struct FetchResult {
  QString requestUrl;
  QString finalUrl;
  QString contentType;
  QByteArray body;
  long httpStatus = 0;
  QString error;

  bool ok() const { return error.isEmpty(); }
};

class HttpClient {
public:
  static void initGlobal();
  static void cleanupGlobal();
  static QString curlVersionString();

  // Synchronous fetch supporting https://, http://, file://, and about:
  static FetchResult fetchSync(const QString &url, int timeoutSec = 20);

  // Built-in about: pages
  static QString builtinPageHtml(const QString &aboutUrl, QString *outTitle = nullptr);
};

class AsyncFetcher : public QObject {
  Q_OBJECT

public:
  explicit AsyncFetcher(QObject *parent = nullptr);

  int fetch(const QString &url, int timeoutSec = 20);

signals:
  void finished(int requestId, const FetchResult &result);

private:
  int m_nextId = 1;
};
