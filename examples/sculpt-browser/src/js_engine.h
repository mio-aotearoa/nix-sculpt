#pragma once

#include <litehtml.h>

#include <functional>
#include <memory>
#include <string>
#include <vector>

struct JSRuntime;
struct JSContext;

struct JsEvalResult {
  bool ok = false;
  std::string output;
  bool domMutated = false;
};

struct JsConsoleEntry {
  std::string level; // "log", "warn", "error"
  std::string message;
};

class JsEngine {
public:
  JsEngine();
  ~JsEngine();

  JsEngine(const JsEngine &) = delete;
  JsEngine &operator=(const JsEngine &) = delete;

  void reset();
  void attachDocument(const std::shared_ptr<litehtml::document> &doc,
                      const std::string &url,
                      const std::string &title);

  void setTitleCallback(std::function<void(const std::string &)> cb);
  void setNavigateCallback(std::function<void(const std::string &)> cb);
  void setConsoleCallback(std::function<void(const std::string &, const std::string &)> cb);

  JsEvalResult eval(const std::string &code, const std::string &filename = "<script>");

  const std::vector<JsConsoleEntry> &consoleLog() const { return m_console; }
  void clearConsole() { m_console.clear(); }

  std::string currentTitle() const { return m_title; }
  std::string currentUrl() const { return m_url; }

  // Internal hooks called by QuickJS C bindings
  void markDomMutated() { m_domMutated = true; }
  void pushConsole(const std::string &level, const std::string &msg);
  void updateTitle(const std::string &title);
  void requestNavigate(const std::string &url);
  std::shared_ptr<litehtml::document> document() const { return m_doc.lock(); }
  uint64_t nextInterruptTick();

private:
  void initContext();
  void destroyContext();

  JSRuntime *m_rt = nullptr;
  JSContext *m_ctx = nullptr;
  std::weak_ptr<litehtml::document> m_doc;
  std::string m_url;
  std::string m_title;
  bool m_domMutated = false;
  uint64_t m_interruptTicks = 0;

  std::vector<JsConsoleEntry> m_console;
  std::function<void(const std::string &)> m_onTitle;
  std::function<void(const std::string &)> m_onNavigate;
  std::function<void(const std::string &, const std::string &)> m_onConsole;
};
