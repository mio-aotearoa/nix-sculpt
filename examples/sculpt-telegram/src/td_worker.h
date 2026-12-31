#pragma once

#include <QJsonArray>
#include <QJsonObject>
#include <QObject>
#include <QString>
#include <QThread>

#include <atomic>

class TdWorker : public QThread {
  Q_OBJECT

 public:
  explicit TdWorker(QObject *parent = nullptr);
  ~TdWorker() override;

  void sendRequest(const QJsonObject &request);
  void setApiCredentials(int apiId, const QString &apiHash);
  void setPhoneNumber(const QString &phone);
  void checkAuthCode(const QString &code);
  void checkPassword(const QString &password);
  void loadChats(int limit = 50);
  void loadChatHistory(qint64 chatId, int limit = 50);
  void sendTextMessage(qint64 chatId, const QString &text);
  void logOut();
  void requestStop();

 signals:
  void authorizationStateChanged(const QString &stateType, const QJsonObject &stateObj);
  void connectionStateChanged(const QString &stateType);
  void chatUpdated(qint64 chatId, const QString &title, const QString &lastMessage, int unreadCount, qint64 order);
  void messageReceived(qint64 chatId, qint64 msgId, const QString &sender, const QString &text, qint64 date);
  void historyLoaded(qint64 chatId, const QJsonArray &messages);
  void userUpdated(qint64 userId, const QString &displayName);
  void errorOccurred(int code, const QString &message);
  void logMessage(const QString &text);

 protected:
  void run() override;

 private:
  void handleUpdate(const QJsonObject &obj);
  void sendTdlibParameters();
  static QString extractMessageText(const QJsonObject &msg);

  int clientId_ = 0;
  int apiId_ = 0;
  QString apiHash_;
  bool waitingForParams_ = false;
  std::atomic<bool> running_{false};
};
