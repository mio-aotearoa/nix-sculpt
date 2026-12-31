#include "td_worker.h"

#include <QByteArray>
#include <QDir>
#include <QJsonDocument>
#include <td/telegram/td_json_client.h>

TdWorker::TdWorker(QObject *parent) : QThread(parent) {
  // Keep TDLib's internal stderr verbosity quiet (errors + warnings only)
  td_execute(R"({"@type":"setLogVerbosityLevel","new_verbosity_level":1})");
  clientId_ = td_create_client_id();
}

TdWorker::~TdWorker() {
  requestStop();
  wait(3000);
}

void TdWorker::requestStop() {
  running_.store(false);
  if (clientId_ > 0) {
    QJsonObject closeReq;
    closeReq["@type"] = "close";
    sendRequest(closeReq);
  }
}

void TdWorker::sendRequest(const QJsonObject &request) {
  if (clientId_ <= 0) {
    return;
  }
  const QByteArray payload = QJsonDocument(request).toJson(QJsonDocument::Compact);
  td_send(clientId_, payload.constData());
}

void TdWorker::setApiCredentials(int apiId, const QString &apiHash) {
  apiId_ = apiId;
  apiHash_ = apiHash.trimmed();
  if (waitingForParams_ && apiId_ > 0 && !apiHash_.isEmpty()) {
    sendTdlibParameters();
  }
}

void TdWorker::sendTdlibParameters() {
  QDir().mkpath("/telegram/db");
  QDir().mkpath("/telegram/files");

  QJsonObject req;
  req["@type"] = "setTdlibParameters";
  req["use_test_dc"] = false;
  req["database_directory"] = "/telegram/db";
  req["files_directory"] = "/telegram/files";
  req["database_encryption_key"] = "";
  req["use_file_database"] = true;
  req["use_chat_info_database"] = true;
  req["use_message_database"] = true;
  req["use_secret_chats"] = true;
  req["api_id"] = apiId_;
  req["api_hash"] = apiHash_;
  req["system_language_code"] = "en";
  req["device_model"] = "Sculpt OS 26.10 (base-hw)";
  req["system_version"] = "Genode/Sculpt 26.10.1";
  req["application_version"] = "0.1.0";

  waitingForParams_ = false;
  emit logMessage("Sending TDLib parameters (MTProto 2.0 over Genode VFS/lxip)...");
  sendRequest(req);
}

void TdWorker::setPhoneNumber(const QString &phone) {
  QJsonObject req;
  req["@type"] = "setAuthenticationPhoneNumber";
  req["phone_number"] = phone.trimmed();
  sendRequest(req);
}

void TdWorker::checkAuthCode(const QString &code) {
  QJsonObject req;
  req["@type"] = "checkAuthenticationCode";
  req["code"] = code.trimmed();
  sendRequest(req);
}

void TdWorker::checkPassword(const QString &password) {
  QJsonObject req;
  req["@type"] = "checkAuthenticationPassword";
  req["password"] = password;
  sendRequest(req);
}

void TdWorker::loadChats(int limit) {
  QJsonObject req;
  req["@type"] = "loadChats";
  QJsonObject chatList;
  chatList["@type"] = "chatListMain";
  req["chat_list"] = chatList;
  req["limit"] = limit;
  sendRequest(req);
}

void TdWorker::loadChatHistory(qint64 chatId, int limit) {
  QJsonObject req;
  req["@type"] = "getChatHistory";
  req["chat_id"] = chatId;
  req["from_message_id"] = 0;
  req["offset"] = 0;
  req["limit"] = limit;
  req["only_local"] = false;
  req["@extra"] = QString("history:%1").arg(chatId);
  sendRequest(req);
}

void TdWorker::sendTextMessage(qint64 chatId, const QString &text) {
  QJsonObject formatted;
  formatted["@type"] = "formattedText";
  formatted["text"] = text;

  QJsonObject content;
  content["@type"] = "inputMessageText";
  content["text"] = formatted;

  QJsonObject req;
  req["@type"] = "sendMessage";
  req["chat_id"] = chatId;
  req["input_message_content"] = content;
  sendRequest(req);
}

void TdWorker::logOut() {
  QJsonObject req;
  req["@type"] = "logOut";
  sendRequest(req);
}

QString TdWorker::extractMessageText(const QJsonObject &msg) {
  const QJsonObject content = msg.value("content").toObject();
  const QString type = content.value("@type").toString();

  if (type == "messageText") {
    return content.value("text").toObject().value("text").toString();
  }
  if (type == "messagePhoto") {
    const QString cap = content.value("caption").toObject().value("text").toString();
    return cap.isEmpty() ? "[Photo]" : QString("[Photo] %1").arg(cap);
  }
  if (type == "messageVideo") {
    const QString cap = content.value("caption").toObject().value("text").toString();
    return cap.isEmpty() ? "[Video]" : QString("[Video] %1").arg(cap);
  }
  if (type == "messageDocument") {
    const QString fname = content.value("document").toObject().value("file_name").toString();
    return fname.isEmpty() ? "[Document]" : QString("[File: %1]").arg(fname);
  }
  if (type == "messageSticker") {
    const QString emoji = content.value("sticker").toObject().value("emoji").toString();
    return emoji.isEmpty() ? "[Sticker]" : QString("[Sticker %1]").arg(emoji);
  }
  if (type == "messageVoiceNote") {
    return "[Voice message]";
  }
  if (type == "messageAudio") {
    return "[Audio]";
  }
  if (type == "messageAnimation") {
    return "[GIF]";
  }
  if (type.isEmpty()) {
    return "";
  }
  return QString("[%1]").arg(type);
}

void TdWorker::run() {
  running_.store(true);

  // Trigger initial authorizationState update from TDLib
  QJsonObject initReq;
  initReq["@type"] = "getOption";
  initReq["name"] = "version";
  sendRequest(initReq);

  while (running_.load()) {
    const char *res = td_receive(0.25);
    if (!res) {
      continue;
    }
    const QJsonDocument doc = QJsonDocument::fromJson(QByteArray(res));
    if (!doc.isObject()) {
      continue;
    }
    handleUpdate(doc.object());
  }
}

void TdWorker::handleUpdate(const QJsonObject &obj) {
  const QString type = obj.value("@type").toString();

  if (type == "updateAuthorizationState") {
    const QJsonObject stateObj = obj.value("authorization_state").toObject();
    const QString stateType = stateObj.value("@type").toString();
    emit logMessage(QString("Auth state: %1").arg(stateType));
    if (stateType == "authorizationStateWaitTdlibParameters") {
      waitingForParams_ = true;
      if (apiId_ > 0 && !apiHash_.isEmpty()) {
        sendTdlibParameters();
      }
    }
    emit authorizationStateChanged(stateType, stateObj);
    return;
  }

  if (type == "updateConnectionState") {
    const QString stateType = obj.value("state").toObject().value("@type").toString();
    emit connectionStateChanged(stateType);
    return;
  }

  if (type == "updateUser") {
    const QJsonObject user = obj.value("user").toObject();
    const qint64 uid = static_cast<qint64>(user.value("id").toDouble());
    const QString first = user.value("first_name").toString();
    const QString last = user.value("last_name").toString();
    const QString full = (first + " " + last).trimmed();
    emit userUpdated(uid, full.isEmpty() ? QString("User %1").arg(uid) : full);
    return;
  }

  if (type == "updateNewChat") {
    const QJsonObject chat = obj.value("chat").toObject();
    const qint64 chatId = static_cast<qint64>(chat.value("id").toDouble());
    const QString title = chat.value("title").toString();
    const int unread = chat.value("unread_count").toInt();
    const QString lastText = extractMessageText(chat.value("last_message").toObject());
    qint64 order = 0;
    const QJsonArray positions = chat.value("positions").toArray();
    if (!positions.isEmpty()) {
      order = positions.first().toObject().value("order").toString().toLongLong();
    }
    emit chatUpdated(chatId, title, lastText, unread, order);
    return;
  }

  if (type == "updateChatLastMessage") {
    const qint64 chatId = static_cast<qint64>(obj.value("chat_id").toDouble());
    const QString lastText = extractMessageText(obj.value("last_message").toObject());
    qint64 order = 0;
    const QJsonArray positions = obj.value("positions").toArray();
    if (!positions.isEmpty()) {
      order = positions.first().toObject().value("order").toString().toLongLong();
    }
    emit chatUpdated(chatId, QString(), lastText, -1, order);
    return;
  }

  if (type == "updateChatReadInbox") {
    const qint64 chatId = static_cast<qint64>(obj.value("chat_id").toDouble());
    const int unread = obj.value("unread_count").toInt();
    emit chatUpdated(chatId, QString(), QString(), unread, -1);
    return;
  }

  if (type == "updateNewMessage") {
    const QJsonObject msg = obj.value("message").toObject();
    const qint64 chatId = static_cast<qint64>(msg.value("chat_id").toDouble());
    const qint64 msgId = static_cast<qint64>(msg.value("id").toDouble());
    const qint64 date = static_cast<qint64>(msg.value("date").toDouble());
    const QJsonObject senderId = msg.value("sender_id").toObject();
    QString sender;
    if (senderId.value("@type").toString() == "messageSenderUser") {
      sender = QString("user:%1").arg(static_cast<qint64>(senderId.value("user_id").toDouble()));
    } else if (senderId.value("@type").toString() == "messageSenderChat") {
      sender = QString("chat:%1").arg(static_cast<qint64>(senderId.value("chat_id").toDouble()));
    }
    emit messageReceived(chatId, msgId, sender, extractMessageText(msg), date);
    return;
  }

  if (type == "messages") {
    const QString extra = obj.value("@extra").toString();
    if (extra.startsWith("history:")) {
      const qint64 chatId = extra.mid(8).toLongLong();
      emit historyLoaded(chatId, obj.value("messages").toArray());
    }
    return;
  }

  if (type == "error") {
    emit errorOccurred(obj.value("code").toInt(), obj.value("message").toString());
    return;
  }
}
