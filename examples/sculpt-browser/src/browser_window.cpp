#include "browser_window.h"

#include <QDir>
#include <QFile>
#include <QHBoxLayout>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QKeySequence>
#include <QLabel>
#include <QLineEdit>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QShortcut>
#include <QSplitter>
#include <QStatusBar>
#include <QTabWidget>
#include <QToolBar>
#include <QUrl>
#include <QVBoxLayout>

namespace {

constexpr const char *kBookmarksPath = "/browser/bookmarks.json";

} // namespace

// =============================================================================
// BrowserTab
// =============================================================================

BrowserTab::BrowserTab(QWidget *parent) : QWidget(parent) {
  auto *layout = new QVBoxLayout(this);
  layout->setContentsMargins(0, 0, 0, 0);
  layout->setSpacing(0);

  m_view = new HtmlView(this);
  m_fetcher = new AsyncFetcher(this);
  layout->addWidget(m_view);

  connect(m_view, &HtmlView::linkClicked, this, [this](const QString &url) {
    navigate(url, true);
  });
  connect(m_view, &HtmlView::linkHovered, this, &BrowserTab::linkHovered);
  connect(m_view, &HtmlView::titleChanged, this, [this](const QString &title) {
    m_currentTitle = title;
    emit stateChanged(this);
  });
  connect(m_view, &HtmlView::jsConsoleMessage, this, &BrowserTab::consoleMessage);
  connect(m_fetcher, &AsyncFetcher::finished, this, &BrowserTab::onFetchFinished);
}

QString BrowserTab::normalizeInputUrl(const QString &input) const {
  const QString s = input.trimmed();
  if (s.isEmpty()) return QStringLiteral("about:home");
  if (s.startsWith(QStringLiteral("about:"), Qt::CaseInsensitive) ||
      s.startsWith(QStringLiteral("http://"), Qt::CaseInsensitive) ||
      s.startsWith(QStringLiteral("https://"), Qt::CaseInsensitive) ||
      s.startsWith(QStringLiteral("file://"), Qt::CaseInsensitive)) {
    return s;
  }
  if (s.startsWith('/')) {
    return QStringLiteral("file://") + s;
  }
  // Treat strings containing spaces or no dot as a DuckDuckGo Lite search query
  if (s.contains(' ') || !s.contains('.')) {
    return QStringLiteral("https://lite.duckduckgo.com/lite/?q=") + QString::fromUtf8(QUrl::toPercentEncoding(s));
  }
  return QStringLiteral("https://") + s;
}

void BrowserTab::navigate(const QString &rawUrl, bool recordHistory) {
  const QString url = normalizeInputUrl(rawUrl);
  m_currentUrl = url;

  if (recordHistory) {
    while (m_history.size() > m_historyIdx + 1) {
      m_history.removeLast();
    }
    if (m_history.isEmpty() || m_history.last() != url) {
      m_history.append(url);
      m_historyIdx = m_history.size() - 1;
    }
  }

  m_currentTitle = QStringLiteral("Loading...");
  m_activeRequestId = m_fetcher->fetch(url, 20);
  emit stateChanged(this);
}

void BrowserTab::goBack() {
  if (!canGoBack()) return;
  --m_historyIdx;
  navigate(m_history.at(m_historyIdx), false);
}

void BrowserTab::goForward() {
  if (!canGoForward()) return;
  ++m_historyIdx;
  navigate(m_history.at(m_historyIdx), false);
}

void BrowserTab::reload() {
  if (!m_currentUrl.isEmpty()) {
    navigate(m_currentUrl, false);
  }
}

void BrowserTab::stop() {
  if (m_activeRequestId != 0) {
    m_activeRequestId = 0;
    m_currentTitle = m_view->pageTitle().isEmpty() ? m_currentUrl : m_view->pageTitle();
    emit stateChanged(this);
  }
}

void BrowserTab::onFetchFinished(int requestId, const FetchResult &res) {
  if (requestId != m_activeRequestId) return;
  m_activeRequestId = 0;

  if (!res.ok()) {
    renderErrorPage(res.requestUrl, res.error);
    emit stateChanged(this);
    return;
  }

  m_currentUrl = res.finalUrl;
  if (m_historyIdx >= 0 && m_historyIdx < m_history.size()) {
    m_history[m_historyIdx] = m_currentUrl;
  }

  QString html;
  if (res.contentType.contains(QStringLiteral("text/plain"), Qt::CaseInsensitive) ||
      res.contentType.contains(QStringLiteral("application/json"), Qt::CaseInsensitive)) {
    html = QStringLiteral("<!doctype html><html><head><title>%1</title>"
                          "<style>body{font-family:\"DejaVu Sans Mono\",monospace;padding:16px;"
                          "background:#0f172a;color:#e2e8f0;white-space:pre-wrap;}</style></head>"
                          "<body>%2</body></html>")
               .arg(m_currentUrl.toHtmlEscaped(),
                    QString::fromUtf8(res.body).toHtmlEscaped());
  } else {
    html = QString::fromUtf8(res.body);
  }

  m_view->setHtml(html, m_currentUrl);
  m_currentTitle = m_view->pageTitle();
  emit stateChanged(this);
}

void BrowserTab::renderErrorPage(const QString &url, const QString &error) {
  const QString html = QStringLiteral(
      "<!doctype html><html><head><title>Connection Error</title>"
      "<style>"
      "body{font-family:\"DejaVu Sans\",sans-serif;background:#111827;color:#e5e7eb;padding:40px;}"
      ".box{max-width:680px;margin:0 auto;background:#1f2937;border:1px solid #ef4444;"
      "border-radius:12px;padding:24px;}"
      "h1{color:#f87171;margin-top:0;font-size:22px;}"
      "code{background:#111827;padding:3px 6px;border-radius:4px;color:#93c5fd;}"
      "a{color:#38bdf8;font-weight:bold;}"
      "</style></head><body><div class=\"box\">"
      "<h1>Unable to Load Page</h1>"
      "<p>URL: <code>%1</code></p>"
      "<p>%2</p>"
      "<p>Check that Sculpt OS networking (<code>nic_router</code> / DHCP) is connected, "
      "or return to <a href=\"about:home\">about:home</a>.</p>"
      "</div></body></html>")
                           .arg(url.toHtmlEscaped(), error.toHtmlEscaped());
  m_view->setHtml(html, url);
  m_currentTitle = QStringLiteral("Load Error");
}

// =============================================================================
// BrowserWindow
// =============================================================================

BrowserWindow::BrowserWindow(const QString &initialUrl, QWidget *parent) : QMainWindow(parent) {
  setWindowTitle(QStringLiteral("Sculpt Browser"));
  resize(1060, 740);

  // Navigation toolbar
  m_navBar = addToolBar(QStringLiteral("Navigation"));
  m_navBar->setMovable(false);
  m_navBar->setStyleSheet(QStringLiteral(
      "QToolBar { background: #1e293b; border-bottom: 1px solid #334155; spacing: 4px; padding: 4px; }"
      "QPushButton { background: #334155; color: #f1f5f9; border: 1px solid #475569; "
      "  border-radius: 5px; padding: 4px 10px; font-weight: bold; }"
      "QPushButton:hover { background: #475569; }"
      "QPushButton:disabled { color: #64748b; background: #1e293b; }"
      "QLineEdit { background: #0f172a; color: #f8fafc; border: 1px solid #475569; "
      "  border-radius: 5px; padding: 5px 10px; }"));

  m_backBtn = new QPushButton(QStringLiteral("<"), this);
  m_fwdBtn = new QPushButton(QStringLiteral(">"), this);
  m_reloadBtn = new QPushButton(QStringLiteral("Reload"), this);
  m_homeBtn = new QPushButton(QStringLiteral("Home"), this);

  m_secBadge = new QLabel(QStringLiteral("LOCAL"), this);
  m_secBadge->setStyleSheet(QStringLiteral(
      "background:#0f766e; color:#ccfbf1; padding:4px 8px; border-radius:4px; font-weight:bold;"));

  m_urlEdit = new QLineEdit(this);
  m_urlEdit->setPlaceholderText(QStringLiteral("Enter URL (https://...) or search..."));

  m_bookmarkBtn = new QPushButton(QStringLiteral("*"), this);
  m_bookmarkBtn->setToolTip(QStringLiteral("Bookmark this page"));

  auto *zoomOutBtn = new QPushButton(QStringLiteral("-"), this);
  m_zoomLabelBtn = new QPushButton(QStringLiteral("100%"), this);
  auto *zoomInBtn = new QPushButton(QStringLiteral("+"), this);
  auto *newTabBtn = new QPushButton(QStringLiteral("+ Tab"), this);
  m_devToolsBtn = new QPushButton(QStringLiteral("DevTools"), this);
  m_devToolsBtn->setCheckable(true);

  m_navBar->addWidget(m_backBtn);
  m_navBar->addWidget(m_fwdBtn);
  m_navBar->addWidget(m_reloadBtn);
  m_navBar->addWidget(m_homeBtn);
  m_navBar->addWidget(m_secBadge);
  m_navBar->addWidget(m_urlEdit);
  m_navBar->addWidget(m_bookmarkBtn);
  m_navBar->addWidget(zoomOutBtn);
  m_navBar->addWidget(m_zoomLabelBtn);
  m_navBar->addWidget(zoomInBtn);
  m_navBar->addWidget(newTabBtn);
  m_navBar->addWidget(m_devToolsBtn);

  // Bookmarks bar
  addToolBarBreak();
  m_bookmarksBar = addToolBar(QStringLiteral("Bookmarks"));
  m_bookmarksBar->setMovable(false);
  m_bookmarksBar->setStyleSheet(QStringLiteral(
      "QToolBar { background: #0f172a; border-bottom: 1px solid #1e293b; spacing: 6px; padding: 3px 6px; }"
      "QPushButton { background: transparent; color: #93c5fd; border: none; padding: 3px 8px; }"
      "QPushButton:hover { background: #1e293b; border-radius: 4px; color: #e0f2fe; }"));

  // Main vertical splitter: Tabs on top, collapsible DevTools drawer below
  m_splitter = new QSplitter(Qt::Vertical, this);
  setCentralWidget(m_splitter);

  m_tabs = new QTabWidget(this);
  m_tabs->setTabsClosable(true);
  m_tabs->setDocumentMode(true);
  m_splitter->addWidget(m_tabs);

  // DevTools drawer (JS Console + REPL + HTML Source)
  m_devTools = new QTabWidget(this);
  auto *consolePage = new QWidget(this);
  auto *consoleLayout = new QVBoxLayout(consolePage);
  consoleLayout->setContentsMargins(4, 4, 4, 4);
  m_consoleOut = new QPlainTextEdit(this);
  m_consoleOut->setReadOnly(true);
  m_consoleOut->setStyleSheet(QStringLiteral(
      "background:#0b1120; color:#e2e8f0; font-family:\"DejaVu Sans Mono\",monospace;"));
  auto *replRow = new QHBoxLayout();
  m_replEdit = new QLineEdit(this);
  m_replEdit->setPlaceholderText(QStringLiteral("QuickJS ES2023 REPL — e.g. document.title = 'Hello Sculpt'"));
  auto *runBtn = new QPushButton(QStringLiteral("Run JS"), this);
  replRow->addWidget(m_replEdit);
  replRow->addWidget(runBtn);
  consoleLayout->addWidget(m_consoleOut);
  consoleLayout->addLayout(replRow);

  m_sourceView = new QPlainTextEdit(this);
  m_sourceView->setReadOnly(true);
  m_sourceView->setStyleSheet(QStringLiteral(
      "background:#0b1120; color:#cbd5e1; font-family:\"DejaVu Sans Mono\",monospace;"));

  m_devTools->addTab(consolePage, QStringLiteral("JS Console (QuickJS-NG)"));
  m_devTools->addTab(m_sourceView, QStringLiteral("HTML Source"));
  m_devTools->setVisible(false);
  m_splitter->addWidget(m_devTools);
  m_splitter->setStretchFactor(0, 4);
  m_splitter->setStretchFactor(1, 1);

  // Status bar
  m_statusLeft = new QLabel(QStringLiteral("Ready"), this);
  m_statusRight = new QLabel(QStringLiteral("litehtml 0.10 | QuickJS-NG 0.18 | libcurl"), this);
  statusBar()->addWidget(m_statusLeft, 1);
  statusBar()->addPermanentWidget(m_statusRight);

  // Signals
  connect(m_backBtn, &QPushButton::clicked, this, [this]() {
    if (auto *t = currentTab()) t->goBack();
  });
  connect(m_fwdBtn, &QPushButton::clicked, this, [this]() {
    if (auto *t = currentTab()) t->goForward();
  });
  connect(m_reloadBtn, &QPushButton::clicked, this, [this]() {
    if (auto *t = currentTab()) {
      if (t->isLoading()) t->stop();
      else t->reload();
    }
  });
  connect(m_homeBtn, &QPushButton::clicked, this, [this]() {
    if (auto *t = currentTab()) t->navigate(QStringLiteral("about:home"));
  });
  connect(m_urlEdit, &QLineEdit::returnPressed, this, &BrowserWindow::onAddressEntered);
  connect(m_bookmarkBtn, &QPushButton::clicked, this, &BrowserWindow::onToggleBookmark);
  connect(zoomOutBtn, &QPushButton::clicked, this, &BrowserWindow::onZoomOut);
  connect(m_zoomLabelBtn, &QPushButton::clicked, this, &BrowserWindow::onZoomReset);
  connect(zoomInBtn, &QPushButton::clicked, this, &BrowserWindow::onZoomIn);
  connect(newTabBtn, &QPushButton::clicked, this, [this]() { onNewTab(QStringLiteral("about:home")); });
  connect(m_devToolsBtn, &QPushButton::clicked, this, &BrowserWindow::onToggleDevTools);
  connect(m_replEdit, &QLineEdit::returnPressed, this, &BrowserWindow::onRunRepl);
  connect(runBtn, &QPushButton::clicked, this, &BrowserWindow::onRunRepl);
  connect(m_tabs, &QTabWidget::tabCloseRequested, this, &BrowserWindow::onCloseTab);
  connect(m_tabs, &QTabWidget::currentChanged, this, &BrowserWindow::onCurrentTabChanged);

  // Keyboard shortcuts
  new QShortcut(QKeySequence(QStringLiteral("Ctrl+T")), this, [this]() { onNewTab(QStringLiteral("about:home")); });
  new QShortcut(QKeySequence(QStringLiteral("Ctrl+W")), this, [this]() { onCloseTab(m_tabs->currentIndex()); });
  new QShortcut(QKeySequence(QStringLiteral("Ctrl+L")), this, [this]() {
    m_urlEdit->setFocus();
    m_urlEdit->selectAll();
  });
  new QShortcut(QKeySequence(QStringLiteral("Ctrl+R")), this, [this]() {
    if (auto *t = currentTab()) t->reload();
  });
  new QShortcut(QKeySequence(QStringLiteral("Ctrl++")), this, this, &BrowserWindow::onZoomIn);
  new QShortcut(QKeySequence(QStringLiteral("Ctrl+-")), this, this, &BrowserWindow::onZoomOut);
  new QShortcut(QKeySequence(QStringLiteral("Ctrl+0")), this, this, &BrowserWindow::onZoomReset);

  loadBookmarks();
  rebuildBookmarksBar();
  onNewTab(initialUrl);
}

BrowserTab *BrowserWindow::currentTab() const {
  return qobject_cast<BrowserTab *>(m_tabs->currentWidget());
}

void BrowserWindow::onNewTab(const QString &url) {
  auto *tab = new BrowserTab(this);
  connect(tab, &BrowserTab::stateChanged, this, &BrowserWindow::onTabStateChanged);
  connect(tab, &BrowserTab::linkHovered, this, [this](const QString &href) {
    m_statusLeft->setText(href.isEmpty() ? QStringLiteral("Ready") : href);
  });
  connect(tab, &BrowserTab::consoleMessage, this, [this, tab](const QString &lvl, const QString &msg) {
    if (tab == currentTab()) {
      appendConsoleLine(lvl, msg);
    }
  });

  const int idx = m_tabs->addTab(tab, QStringLiteral("New Tab"));
  m_tabs->setCurrentIndex(idx);
  tab->navigate(url, true);
}

void BrowserWindow::onCloseTab(int index) {
  if (index < 0 || index >= m_tabs->count()) return;
  QWidget *w = m_tabs->widget(index);
  m_tabs->removeTab(index);
  w->deleteLater();
  if (m_tabs->count() == 0) {
    onNewTab(QStringLiteral("about:home"));
  }
}

void BrowserWindow::onCurrentTabChanged(int /*index*/) {
  syncChromeToCurrentTab();
}

void BrowserWindow::onTabStateChanged(BrowserTab *tab) {
  const int idx = m_tabs->indexOf(tab);
  if (idx >= 0) {
    QString title = tab->currentTitle();
    if (title.size() > 26) {
      title = title.left(24) + QStringLiteral("...");
    }
    m_tabs->setTabText(idx, title.isEmpty() ? QStringLiteral("Tab") : title);
  }
  if (tab == currentTab()) {
    syncChromeToCurrentTab();
  }
}

void BrowserWindow::syncChromeToCurrentTab() {
  auto *tab = currentTab();
  if (!tab) return;

  m_backBtn->setEnabled(tab->canGoBack());
  m_fwdBtn->setEnabled(tab->canGoForward());
  m_reloadBtn->setText(tab->isLoading() ? QStringLiteral("Stop") : QStringLiteral("Reload"));

  const QString url = tab->currentUrl();
  if (!m_urlEdit->hasFocus()) {
    m_urlEdit->setText(url);
  }

  if (url.startsWith(QStringLiteral("https://"), Qt::CaseInsensitive)) {
    m_secBadge->setText(QStringLiteral("HTTPS"));
    m_secBadge->setStyleSheet(QStringLiteral(
        "background:#15803d; color:#dcfce7; padding:4px 8px; border-radius:4px; font-weight:bold;"));
  } else if (url.startsWith(QStringLiteral("http://"), Qt::CaseInsensitive)) {
    m_secBadge->setText(QStringLiteral("HTTP"));
    m_secBadge->setStyleSheet(QStringLiteral(
        "background:#b45309; color:#fef3c7; padding:4px 8px; border-radius:4px; font-weight:bold;"));
  } else {
    m_secBadge->setText(QStringLiteral("LOCAL"));
    m_secBadge->setStyleSheet(QStringLiteral(
        "background:#0f766e; color:#ccfbf1; padding:4px 8px; border-radius:4px; font-weight:bold;"));
  }

  m_bookmarkBtn->setText(isBookmarked(url) ? QStringLiteral("★") : QStringLiteral("☆"));
  m_zoomLabelBtn->setText(QStringLiteral("%1%").arg(static_cast<int>(std::round(tab->view()->zoomFactor() * 100.0))));

  setWindowTitle(tab->currentTitle().isEmpty()
                     ? QStringLiteral("Sculpt Browser")
                     : tab->currentTitle() + QStringLiteral(" — Sculpt Browser"));

  if (m_devTools->isVisible()) {
    m_sourceView->setPlainText(tab->currentSource());
  }
}

void BrowserWindow::onAddressEntered() {
  if (auto *tab = currentTab()) {
    tab->navigate(m_urlEdit->text(), true);
  }
}

void BrowserWindow::onToggleBookmark() {
  auto *tab = currentTab();
  if (!tab) return;
  const QString url = tab->currentUrl();
  for (int i = 0; i < m_bookmarks.size(); ++i) {
    if (m_bookmarks[i].url == url) {
      m_bookmarks.removeAt(i);
      saveBookmarks();
      rebuildBookmarksBar();
      syncChromeToCurrentTab();
      return;
    }
  }
  QString title = tab->currentTitle();
  if (title.isEmpty()) title = url;
  if (title.size() > 22) title = title.left(20) + QStringLiteral("...");
  m_bookmarks.append({title, url});
  saveBookmarks();
  rebuildBookmarksBar();
  syncChromeToCurrentTab();
}

void BrowserWindow::onToggleDevTools() {
  const bool show = m_devToolsBtn->isChecked();
  m_devTools->setVisible(show);
  if (show && currentTab()) {
    m_sourceView->setPlainText(currentTab()->currentSource());
  }
}

void BrowserWindow::onRunRepl() {
  auto *tab = currentTab();
  if (!tab) return;
  const QString code = m_replEdit->text().trimmed();
  if (code.isEmpty()) return;
  m_replEdit->clear();
  appendConsoleLine(QStringLiteral("in"), QStringLiteral("> ") + code);
  JsEvalResult res = tab->view()->evalScript(code);
  appendConsoleLine(res.ok ? QStringLiteral("out") : QStringLiteral("error"),
                    res.output.empty() ? QStringLiteral("undefined") : QString::fromStdString(res.output));
}

void BrowserWindow::onZoomIn() {
  if (auto *tab = currentTab()) {
    tab->view()->setZoomFactor(tab->view()->zoomFactor() + 0.15);
    syncChromeToCurrentTab();
  }
}

void BrowserWindow::onZoomOut() {
  if (auto *tab = currentTab()) {
    tab->view()->setZoomFactor(tab->view()->zoomFactor() - 0.15);
    syncChromeToCurrentTab();
  }
}

void BrowserWindow::onZoomReset() {
  if (auto *tab = currentTab()) {
    tab->view()->setZoomFactor(1.0);
    syncChromeToCurrentTab();
  }
}

void BrowserWindow::loadBookmarks() {
  m_bookmarks.clear();
  QFile f(QString::fromLatin1(kBookmarksPath));
  if (f.open(QIODevice::ReadOnly)) {
    const QJsonDocument doc = QJsonDocument::fromJson(f.readAll());
    if (doc.isArray()) {
      for (const QJsonValue &v : doc.array()) {
        const QJsonObject o = v.toObject();
        const QString title = o.value(QStringLiteral("title")).toString();
        const QString url = o.value(QStringLiteral("url")).toString();
        if (!url.isEmpty()) {
          m_bookmarks.append({title.isEmpty() ? url : title, url});
        }
      }
    }
  }
  if (m_bookmarks.isEmpty()) {
    m_bookmarks = {
        {QStringLiteral("Sculpt Home"), QStringLiteral("about:home")},
        {QStringLiteral("JS Demo"), QStringLiteral("about:js-demo")},
        {QStringLiteral("Genode"), QStringLiteral("https://genode.org")},
        {QStringLiteral("NixOS"), QStringLiteral("https://nixos.org")},
        {QStringLiteral("Example"), QStringLiteral("https://example.com")},
    };
  }
}

void BrowserWindow::saveBookmarks() {
  QDir().mkpath(QStringLiteral("/browser"));
  QJsonArray arr;
  for (const auto &b : m_bookmarks) {
    QJsonObject o;
    o.insert(QStringLiteral("title"), b.title);
    o.insert(QStringLiteral("url"), b.url);
    arr.append(o);
  }
  QFile f(QString::fromLatin1(kBookmarksPath));
  if (f.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
    f.write(QJsonDocument(arr).toJson(QJsonDocument::Indented));
  }
}

void BrowserWindow::rebuildBookmarksBar() {
  m_bookmarksBar->clear();
  for (const auto &b : m_bookmarks) {
    auto *btn = new QPushButton(b.title, m_bookmarksBar);
    btn->setToolTip(b.url);
    const QString target = b.url;
    connect(btn, &QPushButton::clicked, this, [this, target]() {
      if (auto *t = currentTab()) t->navigate(target, true);
    });
    m_bookmarksBar->addWidget(btn);
  }
}

bool BrowserWindow::isBookmarked(const QString &url) const {
  for (const auto &b : m_bookmarks) {
    if (b.url == url) return true;
  }
  return false;
}

void BrowserWindow::appendConsoleLine(const QString &level, const QString &msg) {
  m_consoleOut->appendPlainText(QStringLiteral("[%1] %2").arg(level, msg));
}
