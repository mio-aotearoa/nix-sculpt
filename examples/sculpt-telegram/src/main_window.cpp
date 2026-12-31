#include "main_window.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFormLayout>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSplitter>
#include <QStatusBar>
#include <QVBoxLayout>
#include <algorithm>

MainWindow::MainWindow(QWidget *parent) : QMainWindow(parent) {
  setWindowTitle("Sculpt Telegram (Native Qt6 + TDLib — Zero Linux Kernel)");
  resize(960, 640);

  buildUi();

  worker_ = new TdWorker(this);
  connect(worker_, &TdWorker::authorizationStateChanged, this, &MainWindow::onAuthStateChanged);
  connect(worker_, &TdWorker::connectionStateChanged, this, &MainWindow::onConnectionStateChanged);
  connect(worker_, &TdWorker::chatUpdated, this, &MainWindow::onChatUpdated);
  connect(worker_, &TdWorker::messageReceived, this, &MainWindow::onMessageReceived);
  connect(worker_, &TdWorker::historyLoaded, this, &MainWindow::onHistoryLoaded);
  connect(worker_, &TdWorker::userUpdated, this, &MainWindow::onUserUpdated);
  connect(worker_, &TdWorker::errorOccurred, this, &MainWindow::onError);
  connect(worker_, &TdWorker::logMessage, this, &MainWindow::onLog);

  loadSavedApiConfig();
  worker_->start();
}

MainWindow::~MainWindow() {
  if (worker_) {
    worker_->requestStop();
    worker_->wait(2000);
  }
}

void MainWindow::buildUi() {
  setStyleSheet(R"(
    QMainWindow, QWidget { background-color: #17212b; color: #f5f5f5; font-size: 13px; }
    QLineEdit { background-color: #242f3d; border: 1px solid #304256; border-radius: 6px; padding: 6px 10px; color: #ffffff; }
    QPushButton { background-color: #2b5278; border: none; border-radius: 6px; padding: 7px 14px; color: #ffffff; font-weight: bold; }
    QPushButton:hover { background-color: #366696; }
    QListWidget { background-color: #17212b; border: none; }
    QListWidget::item { padding: 10px 12px; border-bottom: 1px solid #1f2c3a; }
    QListWidget::item:selected { background-color: #2b5278; }
    QTextBrowser { background-color: #0e1621; border: none; padding: 10px; }
  )");

  stack_ = new QStackedWidget(this);
  setCentralWidget(stack_);

  // Page 0: Login / API Setup
  auto *loginPage = new QWidget(this);
  auto *loginOuter = new QVBoxLayout(loginPage);
  loginOuter->addStretch();

  auto *card = new QWidget(loginPage);
  card->setMaximumWidth(460);
  card->setStyleSheet("QWidget { background-color: #1f2c3a; border-radius: 10px; }");
  auto *cardLayout = new QVBoxLayout(card);
  cardLayout->setContentsMargins(24, 24, 24, 24);
  cardLayout->setSpacing(12);

  authTitleLabel_ = new QLabel("Sculpt OS Native Telegram Desktop", card);
  authTitleLabel_->setStyleSheet("font-size: 18px; font-weight: bold; color: #6ab2f2;");
  cardLayout->addWidget(authTitleLabel_);

  authHintLabel_ = new QLabel(
      "Running natively on Genode base-hw microkernel (Qt 6.8.3 + official TDLib 1.8.72 — no Linux kernel, no VM).\n"
      "Enter your Telegram API ID & Hash from my.telegram.org to connect:",
      card);
  authHintLabel_->setWordWrap(true);
  cardLayout->addWidget(authHintLabel_);

  auto *form = new QFormLayout();
  apiIdEdit_ = new QLineEdit(card);
  apiIdEdit_->setPlaceholderText("e.g. 12345678");
  apiHashEdit_ = new QLineEdit(card);
  apiHashEdit_->setPlaceholderText("32-character hex API hash");
  authInputEdit_ = new QLineEdit(card);
  authInputEdit_->setPlaceholderText("+1234567890 / verification code / 2FA password");
  authInputEdit_->setVisible(false);

  form->addRow("API ID:", apiIdEdit_);
  form->addRow("API Hash:", apiHashEdit_);
  form->addRow("Input:", authInputEdit_);
  cardLayout->addLayout(form);

  authErrorLabel_ = new QLabel(card);
  authErrorLabel_->setStyleSheet("color: #ff6b6b;");
  authErrorLabel_->setWordWrap(true);
  cardLayout->addWidget(authErrorLabel_);

  authSubmitBtn_ = new QPushButton("Connect to Telegram", card);
  connect(authSubmitBtn_, &QPushButton::clicked, this, &MainWindow::onSubmitAuth);
  connect(authInputEdit_, &QLineEdit::returnPressed, this, &MainWindow::onSubmitAuth);
  cardLayout->addWidget(authSubmitBtn_);

  auto *centerRow = new QHBoxLayout();
  centerRow->addStretch();
  centerRow->addWidget(card);
  centerRow->addStretch();
  loginOuter->addLayout(centerRow);
  loginOuter->addStretch();
  stack_->addWidget(loginPage);

  // Page 1: Desktop Chat View
  auto *chatPage = new QWidget(this);
  auto *chatLayout = new QVBoxLayout(chatPage);
  chatLayout->setContentsMargins(0, 0, 0, 0);

  auto *splitter = new QSplitter(Qt::Horizontal, chatPage);

  // Left pane: Search + Chat List
  auto *leftPane = new QWidget(splitter);
  auto *leftLayout = new QVBoxLayout(leftPane);
  leftLayout->setContentsMargins(8, 8, 8, 8);
  leftLayout->setSpacing(6);

  auto *topRow = new QHBoxLayout();
  searchEdit_ = new QLineEdit(leftPane);
  searchEdit_->setPlaceholderText("Search chats...");
  connect(searchEdit_, &QLineEdit::textChanged, this, &MainWindow::onSearchChanged);
  auto *refreshBtn = new QPushButton("Sync", leftPane);
  connect(refreshBtn, &QPushButton::clicked, this, [this]() { worker_->loadChats(100); });
  topRow->addWidget(searchEdit_, 1);
  topRow->addWidget(refreshBtn);
  leftLayout->addLayout(topRow);

  chatListWidget_ = new QListWidget(leftPane);
  connect(chatListWidget_, &QListWidget::itemClicked, this, &MainWindow::onChatSelected);
  leftLayout->addWidget(chatListWidget_, 1);

  auto *logoutBtn = new QPushButton("Log Out", leftPane);
  logoutBtn->setStyleSheet("background-color: #5c2b29;");
  connect(logoutBtn, &QPushButton::clicked, this, [this]() { worker_->logOut(); });
  leftLayout->addWidget(logoutBtn);

  // Right pane: Header + Messages + Composer
  auto *rightPane = new QWidget(splitter);
  auto *rightLayout = new QVBoxLayout(rightPane);
  rightLayout->setContentsMargins(0, 0, 0, 0);
  rightLayout->setSpacing(0);

  chatHeaderLabel_ = new QLabel("Select a chat to start messaging", rightPane);
  chatHeaderLabel_->setStyleSheet("background-color: #17212b; padding: 12px 16px; font-size: 15px; font-weight: bold; border-bottom: 1px solid #0e1621;");
  rightLayout->addWidget(chatHeaderLabel_);

  messagesView_ = new QTextBrowser(rightPane);
  messagesView_->setOpenExternalLinks(false);
  rightLayout->addWidget(messagesView_, 1);

  auto *composerBar = new QWidget(rightPane);
  composerBar->setStyleSheet("background-color: #17212b; border-top: 1px solid #0e1621;");
  auto *composerLayout = new QHBoxLayout(composerBar);
  composerLayout->setContentsMargins(10, 8, 10, 8);
  messageInput_ = new QLineEdit(composerBar);
  messageInput_->setPlaceholderText("Write a message...");
  sendBtn_ = new QPushButton("Send", composerBar);
  connect(sendBtn_, &QPushButton::clicked, this, &MainWindow::onSendMessage);
  connect(messageInput_, &QLineEdit::returnPressed, this, &MainWindow::onSendMessage);
  composerLayout->addWidget(messageInput_, 1);
  composerLayout->addWidget(sendBtn_);
  rightLayout->addWidget(composerBar);

  splitter->addWidget(leftPane);
  splitter->addWidget(rightPane);
  splitter->setStretchFactor(0, 1);
  splitter->setStretchFactor(1, 3);
  chatLayout->addWidget(splitter);
  stack_->addWidget(chatPage);

  connStatusLabel_ = new QLabel("TDLib initializing (Sculpt OS base-hw — zero Linux kernel)", this);
  statusBar()->addWidget(connStatusLabel_, 1);
}

void MainWindow::loadSavedApiConfig() {
  QFile f("/telegram/api.json");
  if (!f.open(QIODevice::ReadOnly)) {
    return;
  }
  const QJsonDocument doc = QJsonDocument::fromJson(f.readAll());
  if (!doc.isObject()) {
    return;
  }
  const QJsonObject obj = doc.object();
  const int id = obj.value("api_id").toInt();
  const QString hash = obj.value("api_hash").toString();
  if (id > 0 && !hash.isEmpty()) {
    apiIdEdit_->setText(QString::number(id));
    apiHashEdit_->setText(hash);
    worker_->setApiCredentials(id, hash);
  }
}

void MainWindow::saveApiConfig(int apiId, const QString &apiHash) {
  QDir().mkpath("/telegram");
  QFile f("/telegram/api.json");
  if (!f.open(QIODevice::WriteOnly)) {
    return;
  }
  QJsonObject obj;
  obj["api_id"] = apiId;
  obj["api_hash"] = apiHash;
  f.write(QJsonDocument(obj).toJson(QJsonDocument::Indented));
}

void MainWindow::onAuthStateChanged(const QString &stateType, const QJsonObject &stateObj) {
  currentAuthState_ = stateType;
  authErrorLabel_->clear();

  if (stateType == "authorizationStateWaitTdlibParameters") {
    stack_->setCurrentIndex(0);
    apiIdEdit_->setVisible(true);
    apiHashEdit_->setVisible(true);
    authInputEdit_->setVisible(false);
    authSubmitBtn_->setText("Initialize TDLib");
  } else if (stateType == "authorizationStateWaitPhoneNumber") {
    stack_->setCurrentIndex(0);
    apiIdEdit_->setVisible(false);
    apiHashEdit_->setVisible(false);
    authInputEdit_->setVisible(true);
    authInputEdit_->setEchoMode(QLineEdit::Normal);
    authInputEdit_->clear();
    authInputEdit_->setPlaceholderText("Phone number with country code (e.g. +64...)");
    authHintLabel_->setText("Enter your Telegram phone number:");
    authSubmitBtn_->setText("Send Login Code");
  } else if (stateType == "authorizationStateWaitCode") {
    stack_->setCurrentIndex(0);
    apiIdEdit_->setVisible(false);
    apiHashEdit_->setVisible(false);
    authInputEdit_->setVisible(true);
    authInputEdit_->setEchoMode(QLineEdit::Normal);
    authInputEdit_->clear();
    authInputEdit_->setPlaceholderText("5-digit login code");
    authHintLabel_->setText("Enter the login code sent to your Telegram app / SMS:");
    authSubmitBtn_->setText("Verify Code");
  } else if (stateType == "authorizationStateWaitPassword") {
    stack_->setCurrentIndex(0);
    apiIdEdit_->setVisible(false);
    apiHashEdit_->setVisible(false);
    authInputEdit_->setVisible(true);
    authInputEdit_->setEchoMode(QLineEdit::Password);
    authInputEdit_->clear();
    const QString hint = stateObj.value("password_hint").toString();
    authHintLabel_->setText(hint.isEmpty() ? "Enter your 2FA Cloud Password:"
                                           : QString("Enter your 2FA Cloud Password (hint: %1):").arg(hint));
    authInputEdit_->setPlaceholderText("2FA Password");
    authSubmitBtn_->setText("Unlock Account");
  } else if (stateType == "authorizationStateReady") {
    stack_->setCurrentIndex(1);
    worker_->loadChats(100);
  }
}

void MainWindow::onSubmitAuth() {
  authErrorLabel_->clear();
  if (currentAuthState_ == "authorizationStateWaitTdlibParameters" || currentAuthState_.isEmpty()) {
    bool ok = false;
    const int apiId = apiIdEdit_->text().trimmed().toInt(&ok);
    const QString apiHash = apiHashEdit_->text().trimmed();
    if (!ok || apiId <= 0 || apiHash.length() < 16) {
      authErrorLabel_->setText("Please enter a valid numeric API ID and API Hash from my.telegram.org.");
      return;
    }
    saveApiConfig(apiId, apiHash);
    worker_->setApiCredentials(apiId, apiHash);
  } else if (currentAuthState_ == "authorizationStateWaitPhoneNumber") {
    worker_->setPhoneNumber(authInputEdit_->text());
  } else if (currentAuthState_ == "authorizationStateWaitCode") {
    worker_->checkAuthCode(authInputEdit_->text());
  } else if (currentAuthState_ == "authorizationStateWaitPassword") {
    worker_->checkPassword(authInputEdit_->text());
  }
}

void MainWindow::onConnectionStateChanged(const QString &stateType) {
  QString pretty = stateType;
  if (stateType == "connectionStateReady") {
    pretty = "Connected (MTProto 2.0 — Native Sculpt OS base-hw)";
  } else if (stateType == "connectionStateConnecting") {
    pretty = "Connecting to Telegram DC...";
  } else if (stateType == "connectionStateUpdating") {
    pretty = "Syncing messages...";
  } else if (stateType == "connectionStateWaitingForNetwork") {
    pretty = "Waiting for Sculpt OS NIC / network...";
  }
  connStatusLabel_->setText(pretty);
}

void MainWindow::onUserUpdated(qint64 userId, const QString &displayName) {
  users_.insert(userId, displayName);
}

void MainWindow::onChatUpdated(qint64 chatId, const QString &title, const QString &lastMessage, int unreadCount,
                               qint64 order) {
  auto &entry = chats_[chatId];
  entry.id = chatId;
  if (!title.isEmpty()) {
    entry.title = title;
  }
  if (!lastMessage.isEmpty()) {
    entry.lastMessage = lastMessage;
  }
  if (unreadCount >= 0) {
    entry.unreadCount = unreadCount;
  }
  if (order >= 0) {
    entry.order = order;
  }
  rebuildChatList();
}

void MainWindow::rebuildChatList() {
  const QString filter = searchEdit_ ? searchEdit_->text().trimmed().toLower() : QString();
  QList<ChatEntry> sorted = chats_.values();
  std::sort(sorted.begin(), sorted.end(), [](const ChatEntry &a, const ChatEntry &b) {
    if (a.order != b.order) {
      return a.order > b.order;
    }
    return a.id > b.id;
  });

  chatListWidget_->clear();
  for (const auto &c : sorted) {
    if (!filter.isEmpty() && !c.title.toLower().contains(filter)) {
      continue;
    }
    QString label = c.title.isEmpty() ? QString("Chat %1").arg(c.id) : c.title;
    if (c.unreadCount > 0) {
      label += QString("  (%1)").arg(c.unreadCount);
    }
    if (!c.lastMessage.isEmpty()) {
      QString preview = c.lastMessage.simplified();
      if (preview.length() > 42) {
        preview = preview.left(42) + "...";
      }
      label += "\n" + preview;
    }
    auto *item = new QListWidgetItem(label, chatListWidget_);
    item->setData(Qt::UserRole, c.id);
    if (c.id == activeChatId_) {
      item->setSelected(true);
    }
  }
}

void MainWindow::onSearchChanged(const QString &) {
  rebuildChatList();
}

void MainWindow::onChatSelected(QListWidgetItem *item) {
  if (!item) {
    return;
  }
  activeChatId_ = item->data(Qt::UserRole).toLongLong();
  const auto it = chats_.constFind(activeChatId_);
  chatHeaderLabel_->setText(it != chats_.constEnd() ? it->title : QString("Chat %1").arg(activeChatId_));
  messagesView_->clear();
  worker_->loadChatHistory(activeChatId_, 50);
}

QString MainWindow::resolveSender(const QString &senderKey) const {
  if (senderKey.startsWith("user:")) {
    const qint64 uid = senderKey.mid(5).toLongLong();
    if (users_.contains(uid)) {
      return users_.value(uid);
    }
    return QString("User %1").arg(uid);
  }
  if (senderKey.startsWith("chat:")) {
    const qint64 cid = senderKey.mid(5).toLongLong();
    if (chats_.contains(cid)) {
      return chats_.value(cid).title;
    }
    return QString("Channel %1").arg(cid);
  }
  return "Telegram";
}

void MainWindow::appendMessageHtml(const QString &sender, const QString &text, qint64 date) {
  const QString ts = QDateTime::fromSecsSinceEpoch(date).toString("HH:mm");
  const QString html = QString("<div style='margin:6px 0;padding:8px 10px;background:#182533;border-radius:6px;'>"
                               "<b style='color:#6ab2f2;'>%1</b> "
                               "<span style='color:#7d8e9e;font-size:11px;'>%2</span><br/>%3</div>")
                           .arg(sender.toHtmlEscaped(), ts, text.toHtmlEscaped().replace("\n", "<br/>"));
  messagesView_->append(html);
}

void MainWindow::onHistoryLoaded(qint64 chatId, const QJsonArray &messages) {
  if (chatId != activeChatId_) {
    return;
  }
  messagesView_->clear();
  // TDLib returns newest-first; render oldest-first
  for (int i = messages.size() - 1; i >= 0; --i) {
    const QJsonObject msg = messages.at(i).toObject();
    const qint64 date = static_cast<qint64>(msg.value("date").toDouble());
    const QJsonObject senderId = msg.value("sender_id").toObject();
    QString key;
    if (senderId.value("@type").toString() == "messageSenderUser") {
      key = QString("user:%1").arg(static_cast<qint64>(senderId.value("user_id").toDouble()));
    } else if (senderId.value("@type").toString() == "messageSenderChat") {
      key = QString("chat:%1").arg(static_cast<qint64>(senderId.value("chat_id").toDouble()));
    }
    const QJsonObject content = msg.value("content").toObject();
    QString text;
    if (content.value("@type").toString() == "messageText") {
      text = content.value("text").toObject().value("text").toString();
    } else {
      text = QString("[%1]").arg(content.value("@type").toString());
    }
    appendMessageHtml(resolveSender(key), text, date);
  }
}

void MainWindow::onMessageReceived(qint64 chatId, qint64, const QString &sender, const QString &text, qint64 date) {
  if (chatId == activeChatId_) {
    appendMessageHtml(resolveSender(sender), text, date);
  }
}

void MainWindow::onSendMessage() {
  if (activeChatId_ == 0) {
    return;
  }
  const QString text = messageInput_->text().trimmed();
  if (text.isEmpty()) {
    return;
  }
  messageInput_->clear();
  worker_->sendTextMessage(activeChatId_, text);
}

void MainWindow::onError(int code, const QString &message) {
  const QString msg = QString("TDLib error %1: %2").arg(code).arg(message);
  authErrorLabel_->setText(msg);
  statusBar()->showMessage(msg, 6000);
}

void MainWindow::onLog(const QString &text) {
  statusBar()->showMessage(text, 4000);
}
