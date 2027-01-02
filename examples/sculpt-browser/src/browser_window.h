#pragma once

#include "html_view.h"
#include "http_client.h"

#include <QMainWindow>
#include <QStringList>
#include <QVector>

class QLabel;
class QLineEdit;
class QPlainTextEdit;
class QPushButton;
class QSplitter;
class QTabWidget;
class QToolBar;

struct Bookmark {
  QString title;
  QString url;
};

class BrowserTab : public QWidget {
  Q_OBJECT

public:
  explicit BrowserTab(QWidget *parent = nullptr);

  void navigate(const QString &rawUrl, bool recordHistory = true);
  void goBack();
  void goForward();
  void reload();
  void stop();

  bool canGoBack() const { return m_historyIdx > 0; }
  bool canGoForward() const { return m_historyIdx + 1 < m_history.size(); }
  bool isLoading() const { return m_activeRequestId != 0; }

  QString currentUrl() const { return m_currentUrl; }
  QString currentTitle() const { return m_currentTitle; }
  QString currentSource() const { return m_view->rawHtml(); }
  HtmlView *view() const { return m_view; }

signals:
  void stateChanged(BrowserTab *tab);
  void linkHovered(const QString &url);
  void consoleMessage(const QString &level, const QString &message);

private slots:
  void onFetchFinished(int requestId, const FetchResult &res);

private:
  QString normalizeInputUrl(const QString &input) const;
  void renderErrorPage(const QString &url, const QString &error);

  HtmlView *m_view = nullptr;
  AsyncFetcher *m_fetcher = nullptr;

  QStringList m_history;
  int m_historyIdx = -1;
  int m_activeRequestId = 0;
  QString m_currentUrl;
  QString m_currentTitle;
};

class BrowserWindow : public QMainWindow {
  Q_OBJECT

public:
  explicit BrowserWindow(const QString &initialUrl = QStringLiteral("about:home"),
                         QWidget *parent = nullptr);

private slots:
  void onNewTab(const QString &url = QStringLiteral("about:home"));
  void onCloseTab(int index);
  void onCurrentTabChanged(int index);
  void onTabStateChanged(BrowserTab *tab);
  void onAddressEntered();
  void onToggleBookmark();
  void onToggleDevTools();
  void onRunRepl();
  void onZoomIn();
  void onZoomOut();
  void onZoomReset();

private:
  BrowserTab *currentTab() const;
  void syncChromeToCurrentTab();
  void loadBookmarks();
  void saveBookmarks();
  void rebuildBookmarksBar();
  bool isBookmarked(const QString &url) const;
  void appendConsoleLine(const QString &level, const QString &msg);

  QToolBar *m_navBar = nullptr;
  QToolBar *m_bookmarksBar = nullptr;
  QPushButton *m_backBtn = nullptr;
  QPushButton *m_fwdBtn = nullptr;
  QPushButton *m_reloadBtn = nullptr;
  QPushButton *m_homeBtn = nullptr;
  QLabel *m_secBadge = nullptr;
  QLineEdit *m_urlEdit = nullptr;
  QPushButton *m_bookmarkBtn = nullptr;
  QPushButton *m_zoomLabelBtn = nullptr;
  QPushButton *m_devToolsBtn = nullptr;

  QSplitter *m_splitter = nullptr;
  QTabWidget *m_tabs = nullptr;
  QTabWidget *m_devTools = nullptr;
  QPlainTextEdit *m_consoleOut = nullptr;
  QLineEdit *m_replEdit = nullptr;
  QPlainTextEdit *m_sourceView = nullptr;

  QLabel *m_statusLeft = nullptr;
  QLabel *m_statusRight = nullptr;

  QVector<Bookmark> m_bookmarks;
};
