#pragma once

#include "td_worker.h"

#include <QHash>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMainWindow>
#include <QPushButton>
#include <QStackedWidget>
#include <QTextBrowser>

struct ChatEntry {
  qint64 id = 0;
  QString title;
  QString lastMessage;
  int unreadCount = 0;
  qint64 order = 0;
};

class MainWindow : public QMainWindow {
  Q_OBJECT

 public:
  explicit MainWindow(QWidget *parent = nullptr);
  ~MainWindow() override;

 private slots:
  void onAuthStateChanged(const QString &stateType, const QJsonObject &stateObj);
  void onConnectionStateChanged(const QString &stateType);
  void onChatUpdated(qint64 chatId, const QString &title, const QString &lastMessage, int unreadCount, qint64 order);
  void onMessageReceived(qint64 chatId, qint64 msgId, const QString &sender, const QString &text, qint64 date);
  void onHistoryLoaded(qint64 chatId, const QJsonArray &messages);
  void onUserUpdated(qint64 userId, const QString &displayName);
  void onError(int code, const QString &message);
  void onLog(const QString &text);

  void onSubmitAuth();
  void onChatSelected(QListWidgetItem *item);
  void onSendMessage();
  void onSearchChanged(const QString &filter);

 private:
  void buildUi();
  void loadSavedApiConfig();
  void saveApiConfig(int apiId, const QString &apiHash);
  void rebuildChatList();
  void appendMessageHtml(const QString &sender, const QString &text, qint64 date);
  QString resolveSender(const QString &senderKey) const;

  TdWorker *worker_ = nullptr;
  QStackedWidget *stack_ = nullptr;

  // Login page widgets
  QLabel *authTitleLabel_ = nullptr;
  QLabel *authHintLabel_ = nullptr;
  QLineEdit *apiIdEdit_ = nullptr;
  QLineEdit *apiHashEdit_ = nullptr;
  QLineEdit *authInputEdit_ = nullptr;
  QPushButton *authSubmitBtn_ = nullptr;
  QLabel *authErrorLabel_ = nullptr;
  QString currentAuthState_;

  // Main desktop chat widgets
  QLineEdit *searchEdit_ = nullptr;
  QListWidget *chatListWidget_ = nullptr;
  QLabel *chatHeaderLabel_ = nullptr;
  QTextBrowser *messagesView_ = nullptr;
  QLineEdit *messageInput_ = nullptr;
  QPushButton *sendBtn_ = nullptr;
  QLabel *connStatusLabel_ = nullptr;

  QHash<qint64, ChatEntry> chats_;
  QHash<qint64, QString> users_;
  qint64 activeChatId_ = 0;
};
