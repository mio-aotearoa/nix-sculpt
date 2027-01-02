#include "http_client.h"

#include <QFile>
#include <QMetaObject>
#include <QThread>
#include <QUrl>
#include <QtGlobal>

#include <curl/curl.h>

#include <cstdio>
#include <string>

namespace {

size_t curlWriteCallback(char *ptr, size_t size, size_t nmemb, void *userdata) {
  auto *out = static_cast<QByteArray *>(userdata);
  const size_t total = size * nmemb;
  // Cap single resource fetch at 16 MiB to stay friendly to Sculpt RAM quotas
  constexpr int kMaxBytes = 16 * 1024 * 1024;
  if (out->size() + static_cast<int>(total) > kMaxBytes) {
    return 0;
  }
  out->append(ptr, static_cast<int>(total));
  return total;
}

bool hasCaBundle(const char *path) {
  QFile f(QString::fromUtf8(path));
  return f.exists() && f.size() > 0;
}

} // namespace

void HttpClient::initGlobal() {
  curl_global_init(CURL_GLOBAL_DEFAULT);
}

void HttpClient::cleanupGlobal() {
  curl_global_cleanup();
}

QString HttpClient::curlVersionString() {
  const char *v = curl_version();
  return v ? QString::fromUtf8(v) : QStringLiteral("unknown");
}

QString HttpClient::builtinPageHtml(const QString &aboutUrl, QString *outTitle) {
  const QString lower = aboutUrl.trimmed().toLower();

  if (lower == "about:blank") {
    if (outTitle) *outTitle = QStringLiteral("Blank Page");
    return QStringLiteral(
        "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>Blank Page</title></head>"
        "<body style=\"background:#ffffff;margin:0;\"></body></html>");
  }

  if (lower == "about:js-demo") {
    if (outTitle) *outTitle = QStringLiteral("Sculpt Browser — ES2023 JavaScript & CSS3 Demo");
    return QStringLiteral(R"HTML(<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>Sculpt Browser — ES2023 JavaScript &amp; CSS3 Demo</title>
<style>
  body {
    margin: 0;
    padding: 28px;
    font-family: "DejaVu Sans", sans-serif;
    background: linear-gradient(135deg, #0f172a 0%, #1e293b 100%);
    color: #e2e8f0;
  }
  .container { max-width: 820px; margin: 0 auto; }
  .card {
    background: #1e293b;
    border: 1px solid #334155;
    border-radius: 12px;
    padding: 20px 24px;
    margin-bottom: 18px;
  }
  h1 { color: #38bdf8; margin-top: 0; font-size: 26px; }
  h2 { color: #7dd3fc; margin-top: 0; font-size: 18px; }
  .row { display: flex; gap: 12px; flex-wrap: wrap; margin-top: 12px; }
  .btn {
    display: inline-block;
    background: #0284c7;
    color: #ffffff;
    padding: 8px 16px;
    border-radius: 8px;
    text-decoration: none;
    font-weight: bold;
    cursor: pointer;
  }
  .btn-alt { background: #0f766e; }
  .badge {
    display: inline-block;
    background: #334155;
    color: #a5f3fc;
    padding: 4px 10px;
    border-radius: 6px;
    font-family: "DejaVu Sans Mono", monospace;
    font-size: 13px;
  }
  #js-output {
    background: #0f172a;
    border: 1px solid #38bdf8;
    border-radius: 8px;
    padding: 12px 16px;
    font-family: "DejaVu Sans Mono", monospace;
    color: #4ade80;
    margin-top: 10px;
  }
</style>
</head>
<body>
<div class="container">
  <div class="card">
    <h1>ES2023 JavaScript + HTML5/CSS3 Native Demo</h1>
    <p>Running natively on <b>Sculpt OS 26.10 (Genode base-hw microkernel)</b> with zero Linux kernel and zero VM.</p>
    <p>
      <span class="badge">litehtml 0.10</span>
      <span class="badge">QuickJS-NG 0.18.0</span>
      <span class="badge">Qt 6.8.3</span>
      <span class="badge">libcurl + OpenSSL</span>
    </p>
  </div>

  <div class="card">
    <h2>Live DOM Mutation via QuickJS-NG</h2>
    <p>Click the buttons below to execute ES2023 JavaScript and re-render the live DOM tree:</p>
    <div id="js-output">Waiting for JavaScript...</div>
    <div class="row">
      <a class="btn" href="#" onclick="bumpCounter(); return false;">Increment Counter</a>
      <a class="btn btn-alt" href="#" onclick="runBenchmark(); return false;">Run JS Fibonacci(24)</a>
      <a class="btn" href="about:home">Back to Home</a>
    </div>
  </div>
</div>
<script>
  var clicks = 0;
  function updateOutput(msg) {
    var el = document.getElementById("js-output");
    if (el) el.textContent = msg;
    console.log("[js-demo] " + msg);
  }
  function bumpCounter() {
    clicks += 1;
    updateOutput("Clicked " + clicks + " time(s)! JSON=" + JSON.stringify({clicks: clicks, engine: "QuickJS-NG"}));
  }
  function fib(n) { return n <= 1 ? n : fib(n - 1) + fib(n - 2); }
  function runBenchmark() {
    var v = fib(24);
    updateOutput("ES2023 fib(24) = " + v + " (computed natively on Genode base-hw)");
  }
  updateOutput("QuickJS-NG initialized! Array.from([1,2,3], x => x*x) = [" + Array.from([1,2,3], x => x*x).join(", ") + "]");
</script>
</body>
</html>)HTML");
  }

  // Default: about:home / about:sculpt
  if (outTitle) *outTitle = QStringLiteral("Sculpt OS Native Web Browser");
  const QString qtVer = QString::fromLatin1(qVersion());
  const QString curlVer = curlVersionString().toHtmlEscaped();

  QString html = QStringLiteral(R"HTML(<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>Sculpt OS Native Web Browser</title>
<style>
  body {
    margin: 0;
    padding: 32px 24px;
    font-family: "DejaVu Sans", sans-serif;
    background: linear-gradient(160deg, #0b192c 0%, #162a45 55%, #1d3557 100%);
    color: #e6eef8;
  }
  .wrap { max-width: 900px; margin: 0 auto; }
  .hero {
    background: linear-gradient(135deg, #1b3a5c 0%, #132842 100%);
    border: 1px solid #2e5984;
    border-radius: 14px;
    padding: 26px 30px;
    margin-bottom: 22px;
  }
  .hero h1 { margin: 0 0 8px 0; font-size: 28px; color: #7dd3fc; }
  .hero p { margin: 0; color: #cbd5e1; font-size: 15px; line-height: 1.5; }
  .grid { display: flex; gap: 16px; flex-wrap: wrap; margin-bottom: 22px; }
  .card {
    flex: 1;
    min-width: 240px;
    background: #13243b;
    border: 1px solid #29486d;
    border-radius: 12px;
    padding: 18px 20px;
  }
  .card h2 { margin: 0 0 10px 0; font-size: 16px; color: #93c5fd; }
  .card ul { margin: 0; padding-left: 18px; line-height: 1.7; }
  a { color: #38bdf8; text-decoration: none; font-weight: bold; }
  a:hover { text-decoration: underline; color: #7dd3fc; }
  .meta {
    background: #0d1b2e;
    border: 1px solid #233e5f;
    border-radius: 10px;
    padding: 14px 18px;
    font-family: "DejaVu Sans Mono", monospace;
    font-size: 12px;
    color: #94a3b8;
    line-height: 1.6;
  }
  .ok { color: #4ade80; font-weight: bold; }
</style>
</head>
<body>
<div class="wrap">
  <div class="hero">
    <h1>Sculpt OS Native Web Browser</h1>
    <p>100% native Genode microkernel web browser compiled from source with Nix — zero Linux kernel, zero VirtualBox VM.</p>
  </div>

  <div class="grid">
    <div class="card">
      <h2>Quick Links</h2>
      <ul>
        <li><a href="https://genode.org">Genode OS Framework</a></li>
        <li><a href="https://sculpt.genode.org">Sculpt OS Portal</a></li>
        <li><a href="https://nixos.org">NixOS / Nixpkgs</a></li>
        <li><a href="https://example.com">Example.com (HTTPS Test)</a></li>
        <li><a href="https://lite.duckduckgo.com/lite/">DuckDuckGo Lite Search</a></li>
      </ul>
    </div>
    <div class="card">
      <h2>Built-in Pages</h2>
      <ul>
        <li><a href="about:js-demo">Interactive ES2023 JS + CSS3 Demo</a></li>
        <li><a href="about:home">Home / Start Page</a></li>
        <li><a href="about:blank">Blank Page</a></li>
      </ul>
    </div>
    <div class="card">
      <h2>Native Stack</h2>
      <ul>
        <li><b>Layout:</b> litehtml 0.10 (HTML5 + CSS3)</li>
        <li><b>JavaScript:</b> QuickJS-NG 0.18.0 (ES2023)</li>
        <li><b>Network:</b> libcurl + OpenSSL + vfs_lxip</li>
        <li><b>GUI:</b> Qt %QT_VERSION% (libqgenode)</li>
      </ul>
    </div>
  </div>

  <div class="meta">
    <div><span class="ok">[OK]</span> Runtime: x86_64-genode (ld.lib.so, base-hw microkernel)</div>
    <div><span class="ok">[OK]</span> HTTP/TLS: %CURL_VERSION%</div>
    <div id="js-status">JavaScript check: pending...</div>
  </div>
</div>
<script>
  var el = document.getElementById("js-status");
  if (el) {
    el.textContent = "[OK] JavaScript: QuickJS-NG ES2023 active (2^10 = " + Math.pow(2, 10) + ")";
  }
</script>
</body>
</html>)HTML");
  html.replace(QStringLiteral("%QT_VERSION%"), qtVer);
  html.replace(QStringLiteral("%CURL_VERSION%"), curlVer);
  return html;
}

FetchResult HttpClient::fetchSync(const QString &rawUrl, int timeoutSec) {
  FetchResult res;
  res.requestUrl = rawUrl.trimmed();
  res.finalUrl = res.requestUrl;

  if (res.requestUrl.isEmpty()) {
    res.requestUrl = QStringLiteral("about:home");
    res.finalUrl = res.requestUrl;
  }

  if (res.requestUrl.startsWith(QStringLiteral("about:"), Qt::CaseInsensitive)) {
    QString title;
    res.body = builtinPageHtml(res.requestUrl, &title).toUtf8();
    res.contentType = QStringLiteral("text/html; charset=utf-8");
    res.httpStatus = 200;
    return res;
  }

  if (res.requestUrl.startsWith(QStringLiteral("file://"), Qt::CaseInsensitive)) {
    QUrl u(res.requestUrl);
    const QString localPath = u.toLocalFile();
    QFile f(localPath);
    if (!f.open(QIODevice::ReadOnly)) {
      res.error = QStringLiteral("Failed to open local file: %1 (%2)").arg(localPath, f.errorString());
      return res;
    }
    res.body = f.readAll();
    res.httpStatus = 200;
    if (localPath.endsWith(QStringLiteral(".css"), Qt::CaseInsensitive)) {
      res.contentType = QStringLiteral("text/css");
    } else if (localPath.endsWith(QStringLiteral(".png"), Qt::CaseInsensitive)) {
      res.contentType = QStringLiteral("image/png");
    } else if (localPath.endsWith(QStringLiteral(".jpg"), Qt::CaseInsensitive) ||
               localPath.endsWith(QStringLiteral(".jpeg"), Qt::CaseInsensitive)) {
      res.contentType = QStringLiteral("image/jpeg");
    } else {
      res.contentType = QStringLiteral("text/html; charset=utf-8");
    }
    return res;
  }

  CURL *curl = curl_easy_init();
  if (!curl) {
    res.error = QStringLiteral("curl_easy_init() failed");
    return res;
  }

  char errbuf[CURL_ERROR_SIZE] = {0};
  const QByteArray urlUtf8 = res.requestUrl.toUtf8();

  curl_easy_setopt(curl, CURLOPT_URL, urlUtf8.constData());
  curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, curlWriteCallback);
  curl_easy_setopt(curl, CURLOPT_WRITEDATA, &res.body);
  curl_easy_setopt(curl, CURLOPT_ERRORBUFFER, errbuf);
  curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
  curl_easy_setopt(curl, CURLOPT_MAXREDIRS, 10L);
  curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, 10L);
  curl_easy_setopt(curl, CURLOPT_TIMEOUT, static_cast<long>(timeoutSec));
  curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
  curl_easy_setopt(curl, CURLOPT_ACCEPT_ENCODING, "");
  curl_easy_setopt(curl, CURLOPT_USERAGENT,
                   "Mozilla/5.0 (Genode; Sculpt OS 26.10; x86_64) SculptBrowser/0.1 (litehtml/0.10; QuickJS)");

  // Verify TLS certificates when a CA bundle is available in VFS
  static const char *kCaPaths[] = {
      "/etc/ssl/certs/ca-certificates.crt",
      "/etc/ssl/certs/ca-bundle.crt",
      "/browser/ca-certificates.crt",
  };
  const char *foundCa = nullptr;
  for (const char *p : kCaPaths) {
    if (hasCaBundle(p)) {
      foundCa = p;
      break;
    }
  }
  if (foundCa) {
    curl_easy_setopt(curl, CURLOPT_CAINFO, foundCa);
    curl_easy_setopt(curl, CURLOPT_SSL_VERIFYPEER, 1L);
    curl_easy_setopt(curl, CURLOPT_SSL_VERIFYHOST, 2L);
  } else {
    curl_easy_setopt(curl, CURLOPT_SSL_VERIFYPEER, 0L);
    curl_easy_setopt(curl, CURLOPT_SSL_VERIFYHOST, 0L);
  }

  CURLcode rc = curl_easy_perform(curl);
  if (rc != CURLE_OK) {
    const char *msg = errbuf[0] ? errbuf : curl_easy_strerror(rc);
    res.error = QStringLiteral("Network error (%1): %2").arg(static_cast<int>(rc)).arg(QString::fromUtf8(msg));
  } else {
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &res.httpStatus);
    char *effUrl = nullptr;
    if (curl_easy_getinfo(curl, CURLINFO_EFFECTIVE_URL, &effUrl) == CURLE_OK && effUrl) {
      res.finalUrl = QString::fromUtf8(effUrl);
    }
    char *ct = nullptr;
    if (curl_easy_getinfo(curl, CURLINFO_CONTENT_TYPE, &ct) == CURLE_OK && ct) {
      res.contentType = QString::fromUtf8(ct);
    }
  }

  curl_easy_cleanup(curl);
  return res;
}

AsyncFetcher::AsyncFetcher(QObject *parent) : QObject(parent) {}

int AsyncFetcher::fetch(const QString &url, int timeoutSec) {
  const int reqId = m_nextId++;
  QThread *thread = QThread::create([this, reqId, url, timeoutSec]() {
    FetchResult res = HttpClient::fetchSync(url, timeoutSec);
    QMetaObject::invokeMethod(
        this,
        [this, reqId, res]() { emit finished(reqId, res); },
        Qt::QueuedConnection);
  });
  connect(thread, &QThread::finished, thread, &QObject::deleteLater);
  thread->start();
  return reqId;
}
