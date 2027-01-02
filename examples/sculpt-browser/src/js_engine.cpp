#include "js_engine.h"

extern "C" {
#include <quickjs.h>
}

#include <cstring>
#include <sstream>

namespace {

JSClassID g_elementClassId = 0;

struct ElementHolder {
  std::weak_ptr<litehtml::element> el;
};

std::string escapeHtmlText(const std::string &in) {
  std::string out;
  out.reserve(in.size() + 16);
  for (char c : in) {
    switch (c) {
    case '&': out += "&amp;"; break;
    case '<': out += "&lt;"; break;
    case '>': out += "&gt;"; break;
    default: out.push_back(c); break;
    }
  }
  return out;
}

std::string jsValToStdString(JSContext *ctx, JSValueConst val) {
  const char *s = JS_ToCString(ctx, val);
  if (!s) return {};
  std::string res(s);
  JS_FreeCString(ctx, s);
  return res;
}

void elementFinalizer(JSRuntime * /*rt*/, JSValue val) {
  auto *holder = static_cast<ElementHolder *>(JS_GetOpaque(val, g_elementClassId));
  delete holder;
}

JSClassDef g_elementClassDef = {
    "Element",
    elementFinalizer,
    nullptr,
    nullptr,
    nullptr,
};

JsEngine *getEngine(JSContext *ctx) {
  return static_cast<JsEngine *>(JS_GetContextOpaque(ctx));
}

std::shared_ptr<litehtml::element> getElement(JSContext *ctx, JSValueConst thisVal) {
  auto *holder = static_cast<ElementHolder *>(JS_GetOpaque2(ctx, thisVal, g_elementClassId));
  if (!holder) return nullptr;
  return holder->el.lock();
}

JSValue jsElGetTagName(JSContext *ctx, JSValueConst thisVal) {
  auto el = getElement(ctx, thisVal);
  if (!el) return JS_NewString(ctx, "");
  const char *tag = el->get_tagName();
  return JS_NewString(ctx, tag ? tag : "");
}

JSValue jsElGetId(JSContext *ctx, JSValueConst thisVal) {
  auto el = getElement(ctx, thisVal);
  if (!el) return JS_NewString(ctx, "");
  const char *id = el->get_attr("id", "");
  return JS_NewString(ctx, id ? id : "");
}

JSValue jsElGetTextContent(JSContext *ctx, JSValueConst thisVal) {
  auto el = getElement(ctx, thisVal);
  if (!el) return JS_NewString(ctx, "");
  litehtml::string text;
  el->get_text(text);
  return JS_NewString(ctx, text.c_str());
}

JSValue jsElSetTextContent(JSContext *ctx, JSValueConst thisVal, JSValueConst val) {
  auto el = getElement(ctx, thisVal);
  auto *eng = getEngine(ctx);
  if (!el || !eng) return JS_UNDEFINED;
  auto doc = eng->document();
  if (!doc) return JS_UNDEFINED;

  const std::string escaped = escapeHtmlText(jsValToStdString(ctx, val));
  doc->append_children_from_string(*el, escaped.c_str(), true);
  eng->markDomMutated();
  return JS_UNDEFINED;
}

JSValue jsElSetInnerHtml(JSContext *ctx, JSValueConst thisVal, JSValueConst val) {
  auto el = getElement(ctx, thisVal);
  auto *eng = getEngine(ctx);
  if (!el || !eng) return JS_UNDEFINED;
  auto doc = eng->document();
  if (!doc) return JS_UNDEFINED;

  const std::string html = jsValToStdString(ctx, val);
  doc->append_children_from_string(*el, html.c_str(), true);
  eng->markDomMutated();
  return JS_UNDEFINED;
}

JSValue jsElGetAttribute(JSContext *ctx, JSValueConst thisVal, int argc, JSValueConst *argv) {
  auto el = getElement(ctx, thisVal);
  if (!el || argc < 1) return JS_NULL;
  const std::string name = jsValToStdString(ctx, argv[0]);
  const char *val = el->get_attr(name.c_str(), nullptr);
  return val ? JS_NewString(ctx, val) : JS_NULL;
}

JSValue jsElSetAttribute(JSContext *ctx, JSValueConst thisVal, int argc, JSValueConst *argv) {
  auto el = getElement(ctx, thisVal);
  auto *eng = getEngine(ctx);
  if (!el || !eng || argc < 2) return JS_UNDEFINED;
  const std::string name = jsValToStdString(ctx, argv[0]);
  const std::string val = jsValToStdString(ctx, argv[1]);
  el->set_attr(name.c_str(), val.c_str());
  el->refresh_styles();
  eng->markDomMutated();
  return JS_UNDEFINED;
}

JSValue wrapElement(JSContext *ctx, const std::shared_ptr<litehtml::element> &el) {
  if (!el) return JS_NULL;
  JSValue obj = JS_NewObjectClass(ctx, g_elementClassId);
  if (JS_IsException(obj)) return obj;
  auto *holder = new ElementHolder{el};
  JS_SetOpaque(obj, holder);
  return obj;
}

JSValue jsDocGetElementById(JSContext *ctx, JSValueConst /*thisVal*/, int argc, JSValueConst *argv) {
  auto *eng = getEngine(ctx);
  if (!eng || argc < 1) return JS_NULL;
  auto doc = eng->document();
  if (!doc || !doc->root()) return JS_NULL;
  const std::string id = jsValToStdString(ctx, argv[0]);
  if (id.empty()) return JS_NULL;
  return wrapElement(ctx, doc->root()->select_one("#" + id));
}

JSValue jsDocQuerySelector(JSContext *ctx, JSValueConst /*thisVal*/, int argc, JSValueConst *argv) {
  auto *eng = getEngine(ctx);
  if (!eng || argc < 1) return JS_NULL;
  auto doc = eng->document();
  if (!doc || !doc->root()) return JS_NULL;
  const std::string sel = jsValToStdString(ctx, argv[0]);
  if (sel.empty()) return JS_NULL;
  return wrapElement(ctx, doc->root()->select_one(sel));
}

JSValue jsDocQuerySelectorAll(JSContext *ctx, JSValueConst /*thisVal*/, int argc, JSValueConst *argv) {
  auto *eng = getEngine(ctx);
  JSValue arr = JS_NewArray(ctx);
  if (!eng || argc < 1) return arr;
  auto doc = eng->document();
  if (!doc || !doc->root()) return arr;
  const std::string sel = jsValToStdString(ctx, argv[0]);
  if (sel.empty()) return arr;
  auto list = doc->root()->select_all(sel);
  uint32_t idx = 0;
  for (const auto &el : list) {
    JS_SetPropertyUint32(ctx, arr, idx++, wrapElement(ctx, el));
  }
  return arr;
}

JSValue jsDocGetTitle(JSContext *ctx, JSValueConst /*thisVal*/) {
  auto *eng = getEngine(ctx);
  return JS_NewString(ctx, eng ? eng->currentTitle().c_str() : "");
}

JSValue jsDocSetTitle(JSContext *ctx, JSValueConst /*thisVal*/, JSValueConst val) {
  auto *eng = getEngine(ctx);
  if (eng) eng->updateTitle(jsValToStdString(ctx, val));
  return JS_UNDEFINED;
}

JSValue jsDocGetUrl(JSContext *ctx, JSValueConst /*thisVal*/) {
  auto *eng = getEngine(ctx);
  return JS_NewString(ctx, eng ? eng->currentUrl().c_str() : "");
}

JSValue jsLocGetHref(JSContext *ctx, JSValueConst /*thisVal*/) {
  auto *eng = getEngine(ctx);
  return JS_NewString(ctx, eng ? eng->currentUrl().c_str() : "");
}

JSValue jsLocSetHref(JSContext *ctx, JSValueConst /*thisVal*/, JSValueConst val) {
  auto *eng = getEngine(ctx);
  if (eng) eng->requestNavigate(jsValToStdString(ctx, val));
  return JS_UNDEFINED;
}

JSValue jsConsoleEmit(JSContext *ctx, const char *level, int argc, JSValueConst *argv) {
  auto *eng = getEngine(ctx);
  std::ostringstream oss;
  for (int i = 0; i < argc; ++i) {
    if (i > 0) oss << ' ';
    oss << jsValToStdString(ctx, argv[i]);
  }
  if (eng) eng->pushConsole(level, oss.str());
  return JS_UNDEFINED;
}

JSValue jsConsoleLog(JSContext *ctx, JSValueConst /*thisVal*/, int argc, JSValueConst *argv) {
  return jsConsoleEmit(ctx, "log", argc, argv);
}

JSValue jsConsoleWarn(JSContext *ctx, JSValueConst /*thisVal*/, int argc, JSValueConst *argv) {
  return jsConsoleEmit(ctx, "warn", argc, argv);
}

JSValue jsConsoleError(JSContext *ctx, JSValueConst /*thisVal*/, int argc, JSValueConst *argv) {
  return jsConsoleEmit(ctx, "error", argc, argv);
}

int jsInterruptHandler(JSContext * /*ctx*/, void *opaque) {
  auto *eng = static_cast<JsEngine *>(opaque);
  // Prevent runaway scripts from hanging the Sculpt UI thread
  return eng->nextInterruptTick() > 2000000ULL ? 1 : 0;
}

const JSCFunctionListEntry g_elementProtoFuncs[] = {
    JS_CGETSET_DEF("tagName", jsElGetTagName, nullptr),
    JS_CGETSET_DEF("id", jsElGetId, nullptr),
    JS_CGETSET_DEF("textContent", jsElGetTextContent, jsElSetTextContent),
    JS_CGETSET_DEF("innerText", jsElGetTextContent, jsElSetTextContent),
    JS_CGETSET_DEF("innerHTML", jsElGetTextContent, jsElSetInnerHtml),
    JS_CFUNC_DEF("getAttribute", 1, jsElGetAttribute),
    JS_CFUNC_DEF("setAttribute", 2, jsElSetAttribute),
};

const JSCFunctionListEntry g_documentFuncs[] = {
    JS_CFUNC_DEF("getElementById", 1, jsDocGetElementById),
    JS_CFUNC_DEF("querySelector", 1, jsDocQuerySelector),
    JS_CFUNC_DEF("querySelectorAll", 1, jsDocQuerySelectorAll),
    JS_CGETSET_DEF("title", jsDocGetTitle, jsDocSetTitle),
    JS_CGETSET_DEF("URL", jsDocGetUrl, nullptr),
};

const JSCFunctionListEntry g_locationFuncs[] = {
    JS_CGETSET_DEF("href", jsLocGetHref, jsLocSetHref),
};

const JSCFunctionListEntry g_consoleFuncs[] = {
    JS_CFUNC_DEF("log", 1, jsConsoleLog),
    JS_CFUNC_DEF("info", 1, jsConsoleLog),
    JS_CFUNC_DEF("warn", 1, jsConsoleWarn),
    JS_CFUNC_DEF("error", 1, jsConsoleError),
};

} // namespace

JsEngine::JsEngine() {
  initContext();
}

JsEngine::~JsEngine() {
  destroyContext();
}

void JsEngine::reset() {
  destroyContext();
  m_console.clear();
  initContext();
}

void JsEngine::initContext() {
  m_rt = JS_NewRuntime();
  // Safe bounds for Genode's RAM and pthread stack quotas
  JS_SetMemoryLimit(m_rt, 32 * 1024 * 1024);
  JS_SetMaxStackSize(m_rt, 192 * 1024);
  JS_SetInterruptHandler(m_rt, jsInterruptHandler, this);

  if (g_elementClassId == 0) {
    JS_NewClassID(m_rt, &g_elementClassId);
  }
  JS_NewClass(m_rt, g_elementClassId, &g_elementClassDef);

  m_ctx = JS_NewContext(m_rt);
  JS_SetContextOpaque(m_ctx, this);

  JSValue elProto = JS_NewObject(m_ctx);
  JS_SetPropertyFunctionList(m_ctx, elProto, g_elementProtoFuncs,
                             sizeof(g_elementProtoFuncs) / sizeof(g_elementProtoFuncs[0]));
  JS_SetClassProto(m_ctx, g_elementClassId, elProto);

  JSValue global = JS_GetGlobalObject(m_ctx);

  JSValue docObj = JS_NewObject(m_ctx);
  JS_SetPropertyFunctionList(m_ctx, docObj, g_documentFuncs,
                             sizeof(g_documentFuncs) / sizeof(g_documentFuncs[0]));
  JS_SetPropertyStr(m_ctx, global, "document", docObj);

  JSValue locObj = JS_NewObject(m_ctx);
  JS_SetPropertyFunctionList(m_ctx, locObj, g_locationFuncs,
                             sizeof(g_locationFuncs) / sizeof(g_locationFuncs[0]));
  JS_SetPropertyStr(m_ctx, global, "location", locObj);

  JSValue consoleObj = JS_NewObject(m_ctx);
  JS_SetPropertyFunctionList(m_ctx, consoleObj, g_consoleFuncs,
                             sizeof(g_consoleFuncs) / sizeof(g_consoleFuncs[0]));
  JS_SetPropertyStr(m_ctx, global, "console", consoleObj);

  JSValue navigatorObj = JS_NewObject(m_ctx);
  JS_SetPropertyStr(m_ctx, navigatorObj, "userAgent",
                    JS_NewString(m_ctx, "SculptBrowser/0.1 (Genode; Sculpt OS 26.10; QuickJS-NG)"));
  JS_SetPropertyStr(m_ctx, navigatorObj, "platform", JS_NewString(m_ctx, "Genode x86_64"));
  JS_SetPropertyStr(m_ctx, global, "navigator", navigatorObj);

  JS_SetPropertyStr(m_ctx, global, "window", JS_DupValue(m_ctx, global));
  JS_SetPropertyStr(m_ctx, global, "self", JS_DupValue(m_ctx, global));

  JS_FreeValue(m_ctx, global);
}

void JsEngine::destroyContext() {
  if (m_ctx) {
    JS_FreeContext(m_ctx);
    m_ctx = nullptr;
  }
  if (m_rt) {
    JS_FreeRuntime(m_rt);
    m_rt = nullptr;
  }
}

void JsEngine::attachDocument(const std::shared_ptr<litehtml::document> &doc,
                              const std::string &url,
                              const std::string &title) {
  m_doc = doc;
  m_url = url;
  m_title = title;
}

void JsEngine::setTitleCallback(std::function<void(const std::string &)> cb) {
  m_onTitle = std::move(cb);
}

void JsEngine::setNavigateCallback(std::function<void(const std::string &)> cb) {
  m_onNavigate = std::move(cb);
}

void JsEngine::setConsoleCallback(std::function<void(const std::string &, const std::string &)> cb) {
  m_onConsole = std::move(cb);
}

void JsEngine::pushConsole(const std::string &level, const std::string &msg) {
  m_console.push_back({level, msg});
  if (m_onConsole) m_onConsole(level, msg);
}

void JsEngine::updateTitle(const std::string &title) {
  m_title = title;
  if (m_onTitle) m_onTitle(title);
}

void JsEngine::requestNavigate(const std::string &url) {
  if (m_onNavigate) m_onNavigate(url);
}

uint64_t JsEngine::nextInterruptTick() {
  return ++m_interruptTicks;
}

JsEvalResult JsEngine::eval(const std::string &code, const std::string &filename) {
  JsEvalResult result;
  if (!m_ctx) {
    result.output = "JS context not initialized";
    return result;
  }

  m_domMutated = false;
  m_interruptTicks = 0;

  JSValue val = JS_Eval(m_ctx, code.c_str(), code.size(), filename.c_str(), JS_EVAL_TYPE_GLOBAL);
  if (JS_IsException(val)) {
    JSValue exc = JS_GetException(m_ctx);
    result.ok = false;
    result.output = jsValToStdString(m_ctx, exc);
    pushConsole("error", result.output);
    JS_FreeValue(m_ctx, exc);
  } else {
    result.ok = true;
    if (!JS_IsUndefined(val)) {
      result.output = jsValToStdString(m_ctx, val);
    }
    JS_FreeValue(m_ctx, val);
  }

  // Drain pending microtasks (Promises)
  JSContext *pendingCtx = nullptr;
  for (int i = 0; i < 64; ++i) {
    int err = JS_ExecutePendingJob(m_rt, &pendingCtx);
    if (err <= 0) break;
  }

  result.domMutated = m_domMutated;
  return result;
}
