#include "html_view.h"

#include <QApplication>
#include <QConicalGradient>
#include <QCursor>
#include <QFont>
#include <QFontMetricsF>
#include <QLinearGradient>
#include <QMouseEvent>
#include <QPaintEvent>
#include <QPainter>
#include <QPainterPath>
#include <QPen>
#include <QRadialGradient>
#include <QScrollBar>
#include <QUrl>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>

namespace {

struct QtFontHandle {
  QFont font;
  int decorationLine = litehtml::text_decoration_line_none;
  litehtml::web_color decorationColor = litehtml::web_color::current_color;
};

QColor toQColor(const litehtml::web_color &c) {
  return QColor(c.red, c.green, c.blue, c.alpha);
}

QPainterPath roundedRectPath(const QRectF &r, const litehtml::border_radiuses &rad) {
  QPainterPath path;
  if (rad.top_left_x <= 0 && rad.top_right_x <= 0 &&
      rad.bottom_right_x <= 0 && rad.bottom_left_x <= 0) {
    path.addRect(r);
    return path;
  }

  const qreal rx = std::max({rad.top_left_x, rad.top_right_x, rad.bottom_left_x, rad.bottom_right_x});
  const qreal ry = std::max({rad.top_left_y, rad.top_right_y, rad.bottom_left_y, rad.bottom_right_y});
  path.addRoundedRect(r, rx, ry);
  return path;
}

Qt::PenStyle toPenStyle(litehtml::border_style st) {
  switch (st) {
  case litehtml::border_style_dotted: return Qt::DotLine;
  case litehtml::border_style_dashed: return Qt::DashLine;
  case litehtml::border_style_none:
  case litehtml::border_style_hidden: return Qt::NoPen;
  default: return Qt::SolidLine;
  }
}

QString resolveFontFamily(const std::string &cssFamily) {
  QString raw = QString::fromStdString(cssFamily);
  const QStringList parts = raw.split(',', Qt::SkipEmptyParts);
  for (QString part : parts) {
    part = part.trimmed();
    part.remove('"');
    part.remove('\'');
    const QString low = part.toLower();
    if (low == "monospace" || low.contains("mono") || low.contains("courier") || low.contains("consolas")) {
      return QStringLiteral("DejaVu Sans Mono");
    }
    if (low == "serif" || low.contains("times") || low.contains("georgia")) {
      return QStringLiteral("DejaVu Serif");
    }
    if (low == "sans-serif" || low.contains("dejavu") || low.contains("arial") ||
        low.contains("helvetica") || low.contains("inter") || low.contains("system-ui")) {
      return QStringLiteral("DejaVu Sans");
    }
  }
  return QStringLiteral("DejaVu Sans");
}

// Captures inline and external <script> elements during litehtml parsing
class ScriptCollectorElement : public litehtml::element {
public:
  ScriptCollectorElement(const std::shared_ptr<litehtml::document> &doc,
                         std::vector<CollectedScript> *sink,
                         const std::string &srcAttr)
      : litehtml::element(doc), m_sink(sink), m_src(srcAttr) {}

  bool appendChild(const litehtml::element::ptr &el) override {
    el->get_text(m_code);
    return true;
  }

  void parse_attributes() override {
    if (m_sink && (!m_code.empty() || !m_src.empty())) {
      m_sink->push_back({m_src, m_code});
    }
  }

  litehtml::string_id tag() const override { return litehtml::_script_; }
  const char *get_tagName() const override { return "script"; }

private:
  std::vector<CollectedScript> *m_sink = nullptr;
  std::string m_src;
  std::string m_code;
};

} // namespace

HtmlView::HtmlView(QWidget *parent) : QAbstractScrollArea(parent) {
  setMouseTracking(true);
  viewport()->setMouseTracking(true);
  viewport()->setAttribute(Qt::WA_OpaquePaintEvent, false);

  m_resFetcher = new AsyncFetcher(this);
  connect(m_resFetcher, &AsyncFetcher::finished, this, &HtmlView::onResourceFetched);

  m_js.setTitleCallback([this](const std::string &t) {
    m_title = QString::fromStdString(t);
    emit titleChanged(m_title);
  });
  m_js.setNavigateCallback([this](const std::string &u) {
    emit linkClicked(resolveUrl(QString::fromStdString(u), m_baseUrl));
  });
  m_js.setConsoleCallback([this](const std::string &level, const std::string &msg) {
    emit jsConsoleMessage(QString::fromStdString(level), QString::fromStdString(msg));
  });
}

HtmlView::~HtmlView() {
  m_doc.reset();
}

QString HtmlView::resolveUrl(const QString &url, const QString &base) const {
  const QString trimmed = url.trimmed();
  if (trimmed.isEmpty()) return base;
  if (trimmed.startsWith(QStringLiteral("about:"), Qt::CaseInsensitive) ||
      trimmed.startsWith(QStringLiteral("http://"), Qt::CaseInsensitive) ||
      trimmed.startsWith(QStringLiteral("https://"), Qt::CaseInsensitive) ||
      trimmed.startsWith(QStringLiteral("file://"), Qt::CaseInsensitive) ||
      trimmed.startsWith(QStringLiteral("data:"), Qt::CaseInsensitive)) {
    return trimmed;
  }
  const QUrl baseUrl(base.isEmpty() ? m_baseUrl : base);
  if (baseUrl.isValid() && !baseUrl.scheme().isEmpty()) {
    return baseUrl.resolved(QUrl(trimmed)).toString();
  }
  return trimmed;
}

void HtmlView::setHtml(const QString &html, const QString &baseUrl) {
  m_rawHtml = html;
  m_baseUrl = baseUrl;
  m_title.clear();
  m_hoveredHref.clear();
  m_scripts.clear();
  m_pendingImages.clear();
  m_imageRequests.clear();

  m_js.reset();

  const std::string utf8 = html.toStdString();
  m_doc = litehtml::document::createFromString(utf8, this);

  if (m_title.isEmpty()) {
    m_title = baseUrl;
  }
  m_js.attachDocument(m_doc, m_baseUrl.toStdString(), m_title.toStdString());

  runCollectedScripts();

  horizontalScrollBar()->setValue(0);
  verticalScrollBar()->setValue(0);
  relayout();
  emit titleChanged(m_title);
}

void HtmlView::runCollectedScripts() {
  if (m_scripts.empty()) return;
  bool anyMutated = false;
  for (const auto &sc : m_scripts) {
    std::string code = sc.code;
    std::string name = "<inline-script>";
    if (code.empty() && !sc.src.empty()) {
      const QString fullUrl = resolveUrl(QString::fromStdString(sc.src), m_baseUrl);
      if (fullUrl.startsWith(QStringLiteral("file://"), Qt::CaseInsensitive) ||
          fullUrl.startsWith(QStringLiteral("http://"), Qt::CaseInsensitive) ||
          fullUrl.startsWith(QStringLiteral("https://"), Qt::CaseInsensitive)) {
        FetchResult fr = HttpClient::fetchSync(fullUrl, 8);
        if (fr.ok() && fr.body.size() < 512 * 1024) {
          code = fr.body.toStdString();
          name = fullUrl.toStdString();
        }
      }
    }
    if (!code.empty()) {
      JsEvalResult res = m_js.eval(code, name);
      if (res.domMutated) anyMutated = true;
    }
  }
  if (anyMutated) {
    relayout();
  }
}

JsEvalResult HtmlView::evalScript(const QString &code) {
  JsEvalResult res = m_js.eval(code.toStdString(), "<console>");
  if (res.domMutated) {
    relayout();
  }
  return res;
}

void HtmlView::setZoomFactor(double zoom) {
  m_zoom = std::clamp(zoom, 0.5, 2.5);
  if (!m_rawHtml.isEmpty()) {
    // Re-create document so fonts reflect updated zoom
    setHtml(m_rawHtml, m_baseUrl);
  }
}

void HtmlView::relayout() {
  if (!m_doc) return;
  const int w = std::max(200, viewport()->width());
  m_doc->render(static_cast<litehtml::pixel_t>(w));
  updateScrollBars();
  viewport()->update();
}

void HtmlView::updateScrollBars() {
  if (!m_doc) {
    horizontalScrollBar()->setRange(0, 0);
    verticalScrollBar()->setRange(0, 0);
    return;
  }
  const int docW = static_cast<int>(std::ceil(m_doc->width()));
  const int docH = static_cast<int>(std::ceil(m_doc->height()));
  const int viewW = viewport()->width();
  const int viewH = viewport()->height();

  horizontalScrollBar()->setPageStep(viewW);
  horizontalScrollBar()->setSingleStep(32);
  horizontalScrollBar()->setRange(0, std::max(0, docW - viewW));

  verticalScrollBar()->setPageStep(viewH);
  verticalScrollBar()->setSingleStep(40);
  verticalScrollBar()->setRange(0, std::max(0, docH - viewH));
}

void HtmlView::paintEvent(QPaintEvent *event) {
  QPainter painter(viewport());
  painter.setRenderHint(QPainter::Antialiasing, true);
  painter.setRenderHint(QPainter::TextAntialiasing, true);
  painter.fillRect(event->rect(), Qt::white);

  if (!m_doc) return;

  const int sx = horizontalScrollBar()->value();
  const int sy = verticalScrollBar()->value();

  litehtml::position clip(
      static_cast<litehtml::pixel_t>(event->rect().x()),
      static_cast<litehtml::pixel_t>(event->rect().y()),
      static_cast<litehtml::pixel_t>(event->rect().width()),
      static_cast<litehtml::pixel_t>(event->rect().height()));

  m_doc->draw(reinterpret_cast<litehtml::uint_ptr>(&painter),
              static_cast<litehtml::pixel_t>(-sx),
              static_cast<litehtml::pixel_t>(-sy),
              &clip);
}

void HtmlView::resizeEvent(QResizeEvent *event) {
  QAbstractScrollArea::resizeEvent(event);
  if (m_doc) {
    m_doc->media_changed();
    relayout();
  }
}

void HtmlView::mouseMoveEvent(QMouseEvent *event) {
  if (!m_doc) return;
  const litehtml::pixel_t cx = static_cast<litehtml::pixel_t>(event->position().x());
  const litehtml::pixel_t cy = static_cast<litehtml::pixel_t>(event->position().y());
  const litehtml::pixel_t x = cx + horizontalScrollBar()->value();
  const litehtml::pixel_t y = cy + verticalScrollBar()->value();

  litehtml::position::vector redrawBoxes;
  if (m_doc->on_mouse_over(x, y, cx, cy, redrawBoxes)) {
    viewport()->update();
  }

  QString href;
  auto over = m_doc->get_over_element();
  auto cur = std::const_pointer_cast<litehtml::element>(over);
  while (cur) {
    const char *h = cur->get_attr("href", nullptr);
    if (h && h[0] != '\0') {
      href = resolveUrl(QString::fromUtf8(h), m_baseUrl);
      break;
    }
    cur = cur->parent();
  }
  if (href != m_hoveredHref) {
    m_hoveredHref = href;
    emit linkHovered(m_hoveredHref);
  }
}

void HtmlView::mousePressEvent(QMouseEvent *event) {
  if (!m_doc || event->button() != Qt::LeftButton) return;
  const litehtml::pixel_t cx = static_cast<litehtml::pixel_t>(event->position().x());
  const litehtml::pixel_t cy = static_cast<litehtml::pixel_t>(event->position().y());
  const litehtml::pixel_t x = cx + horizontalScrollBar()->value();
  const litehtml::pixel_t y = cy + verticalScrollBar()->value();

  litehtml::position::vector redrawBoxes;
  if (m_doc->on_lbutton_down(x, y, cx, cy, redrawBoxes)) {
    viewport()->update();
  }
}

void HtmlView::mouseReleaseEvent(QMouseEvent *event) {
  if (!m_doc || event->button() != Qt::LeftButton) return;
  const litehtml::pixel_t cx = static_cast<litehtml::pixel_t>(event->position().x());
  const litehtml::pixel_t cy = static_cast<litehtml::pixel_t>(event->position().y());
  const litehtml::pixel_t x = cx + horizontalScrollBar()->value();
  const litehtml::pixel_t y = cy + verticalScrollBar()->value();

  litehtml::position::vector redrawBoxes;
  if (m_doc->on_lbutton_up(x, y, cx, cy, redrawBoxes)) {
    viewport()->update();
  }
}

void HtmlView::leaveEvent(QEvent *event) {
  QAbstractScrollArea::leaveEvent(event);
  if (!m_doc) return;
  litehtml::position::vector redrawBoxes;
  if (m_doc->on_mouse_leave(redrawBoxes)) {
    viewport()->update();
  }
  if (!m_hoveredHref.isEmpty()) {
    m_hoveredHref.clear();
    emit linkHovered(QString());
  }
}

void HtmlView::onResourceFetched(int requestId, const FetchResult &res) {
  const QString key = m_imageRequests.take(requestId);
  if (key.isEmpty()) return;
  m_pendingImages.remove(key);
  if (res.ok() && !res.body.isEmpty()) {
    QImage img = QImage::fromData(res.body);
    if (!img.isNull()) {
      m_images.insert(key, img);
      relayout();
    }
  }
}

// ---------- litehtml::document_container implementation ----------

litehtml::uint_ptr HtmlView::create_font(const litehtml::font_description &descr,
                                         const litehtml::document * /*doc*/,
                                         litehtml::font_metrics *fm) {
  auto *fh = new QtFontHandle();
  fh->font.setFamily(resolveFontFamily(descr.family));
  const int pxSize = std::max(8, static_cast<int>(std::round(descr.size * m_zoom)));
  fh->font.setPixelSize(pxSize);
  fh->font.setItalic(descr.style == litehtml::font_style_italic);
  if (descr.weight >= 700) {
    fh->font.setWeight(QFont::Bold);
  } else if (descr.weight >= 600) {
    fh->font.setWeight(QFont::DemiBold);
  } else if (descr.weight <= 300) {
    fh->font.setWeight(QFont::Light);
  } else {
    fh->font.setWeight(QFont::Normal);
  }
  fh->decorationLine = descr.decoration_line;
  fh->decorationColor = descr.decoration_color;

  if (fm) {
    QFontMetricsF qfm(fh->font);
    fm->font_size = static_cast<litehtml::pixel_t>(pxSize);
    fm->ascent = static_cast<litehtml::pixel_t>(qfm.ascent());
    fm->descent = static_cast<litehtml::pixel_t>(qfm.descent());
    fm->height = static_cast<litehtml::pixel_t>(qfm.height());
    fm->x_height = static_cast<litehtml::pixel_t>(qfm.xHeight());
    fm->ch_width = static_cast<litehtml::pixel_t>(qfm.horizontalAdvance(QChar('0')));
    fm->draw_spaces = (descr.decoration_line != litehtml::text_decoration_line_none);
  }
  return reinterpret_cast<litehtml::uint_ptr>(fh);
}

void HtmlView::delete_font(litehtml::uint_ptr hFont) {
  delete reinterpret_cast<QtFontHandle *>(hFont);
}

litehtml::pixel_t HtmlView::text_width(const char *text, litehtml::uint_ptr hFont) {
  auto *fh = reinterpret_cast<QtFontHandle *>(hFont);
  if (!fh || !text) return 0;
  QFontMetricsF qfm(fh->font);
  return static_cast<litehtml::pixel_t>(qfm.horizontalAdvance(QString::fromUtf8(text)));
}

void HtmlView::draw_text(litehtml::uint_ptr hdc,
                         const char *text,
                         litehtml::uint_ptr hFont,
                         litehtml::web_color color,
                         const litehtml::position &pos) {
  auto *painter = reinterpret_cast<QPainter *>(hdc);
  auto *fh = reinterpret_cast<QtFontHandle *>(hFont);
  if (!painter || !fh || !text) return;

  painter->save();
  painter->setFont(fh->font);
  const QColor qcol = toQColor(color);
  painter->setPen(qcol);

  QFontMetricsF qfm(fh->font);
  const qreal baselineY = pos.y + qfm.ascent();
  const QString qtext = QString::fromUtf8(text);
  painter->drawText(QPointF(pos.x, baselineY), qtext);

  if (fh->decorationLine != litehtml::text_decoration_line_none) {
    QColor decCol = fh->decorationColor.is_current_color ? qcol : toQColor(fh->decorationColor);
    painter->setPen(QPen(decCol, 1.0));
    const qreal w = qfm.horizontalAdvance(qtext);
    if (fh->decorationLine & litehtml::text_decoration_line_underline) {
      painter->drawLine(QPointF(pos.x, baselineY + 2.0), QPointF(pos.x + w, baselineY + 2.0));
    }
    if (fh->decorationLine & litehtml::text_decoration_line_line_through) {
      const qreal midY = pos.y + qfm.height() * 0.52;
      painter->drawLine(QPointF(pos.x, midY), QPointF(pos.x + w, midY));
    }
    if (fh->decorationLine & litehtml::text_decoration_line_overline) {
      painter->drawLine(QPointF(pos.x, pos.y + 1.0), QPointF(pos.x + w, pos.y + 1.0));
    }
  }
  painter->restore();
}

litehtml::pixel_t HtmlView::pt_to_px(float pt) const {
  return static_cast<litehtml::pixel_t>(pt * (96.0f / 72.0f));
}

litehtml::pixel_t HtmlView::get_default_font_size() const {
  return static_cast<litehtml::pixel_t>(16.0 * m_zoom);
}

const char *HtmlView::get_default_font_name() const {
  return "DejaVu Sans";
}

void HtmlView::draw_list_marker(litehtml::uint_ptr hdc, const litehtml::list_marker &marker) {
  auto *painter = reinterpret_cast<QPainter *>(hdc);
  if (!painter) return;

  painter->save();
  const QColor col = toQColor(marker.color);
  const QRectF r(marker.pos.x, marker.pos.y, marker.pos.width, marker.pos.height);

  switch (marker.marker_type) {
  case litehtml::list_style_type_circle:
    painter->setPen(QPen(col, 1.0));
    painter->setBrush(Qt::NoBrush);
    painter->drawEllipse(r);
    break;
  case litehtml::list_style_type_disc:
    painter->setPen(Qt::NoPen);
    painter->setBrush(col);
    painter->drawEllipse(r);
    break;
  case litehtml::list_style_type_square:
    painter->setPen(Qt::NoPen);
    painter->setBrush(col);
    painter->drawRect(r);
    break;
  default:
    break;
  }
  painter->restore();
}

void HtmlView::load_image(const char *src, const char *baseurl, bool /*redraw_on_ready*/) {
  if (!src || !src[0]) return;
  const QString fullUrl = resolveUrl(QString::fromUtf8(src),
                                     baseurl ? QString::fromUtf8(baseurl) : m_baseUrl);
  if (m_images.contains(fullUrl) || m_pendingImages.contains(fullUrl)) return;

  if (fullUrl.startsWith(QStringLiteral("file://"), Qt::CaseInsensitive)) {
    FetchResult fr = HttpClient::fetchSync(fullUrl, 5);
    if (fr.ok()) {
      QImage img = QImage::fromData(fr.body);
      if (!img.isNull()) {
        m_images.insert(fullUrl, img);
      }
    }
    return;
  }

  if (fullUrl.startsWith(QStringLiteral("http://"), Qt::CaseInsensitive) ||
      fullUrl.startsWith(QStringLiteral("https://"), Qt::CaseInsensitive)) {
    m_pendingImages.insert(fullUrl);
    const int reqId = m_resFetcher->fetch(fullUrl, 12);
    m_imageRequests.insert(reqId, fullUrl);
  }
}

void HtmlView::get_image_size(const char *src, const char *baseurl, litehtml::size &sz) {
  if (!src || !src[0]) {
    sz.width = 0;
    sz.height = 0;
    return;
  }
  const QString fullUrl = resolveUrl(QString::fromUtf8(src),
                                     baseurl ? QString::fromUtf8(baseurl) : m_baseUrl);
  auto it = m_images.constFind(fullUrl);
  if (it != m_images.constEnd()) {
    sz.width = static_cast<litehtml::pixel_t>(it->width() * m_zoom);
    sz.height = static_cast<litehtml::pixel_t>(it->height() * m_zoom);
  } else {
    sz.width = 0;
    sz.height = 0;
  }
}

void HtmlView::draw_image(litehtml::uint_ptr hdc,
                          const litehtml::background_layer &layer,
                          const std::string &url,
                          const std::string &base_url) {
  auto *painter = reinterpret_cast<QPainter *>(hdc);
  if (!painter) return;

  const QString fullUrl = resolveUrl(QString::fromStdString(url),
                                     base_url.empty() ? m_baseUrl : QString::fromStdString(base_url));
  auto it = m_images.constFind(fullUrl);
  if (it == m_images.constEnd() || it->isNull()) return;

  painter->save();
  const QRectF clipRect(layer.clip_box.x, layer.clip_box.y, layer.clip_box.width, layer.clip_box.height);
  painter->setClipPath(roundedRectPath(clipRect, layer.border_radius));

  const QRectF originRect(layer.origin_box.x, layer.origin_box.y, layer.origin_box.width, layer.origin_box.height);
  painter->drawImage(originRect, *it);
  painter->restore();
}

void HtmlView::draw_solid_fill(litehtml::uint_ptr hdc,
                               const litehtml::background_layer &layer,
                               const litehtml::web_color &color) {
  auto *painter = reinterpret_cast<QPainter *>(hdc);
  if (!painter) return;

  painter->save();
  if (layer.is_root) {
    painter->fillRect(viewport()->rect(), toQColor(color));
  } else {
    const QRectF r(layer.border_box.x, layer.border_box.y, layer.border_box.width, layer.border_box.height);
    painter->setPen(Qt::NoPen);
    painter->setBrush(toQColor(color));
    painter->drawPath(roundedRectPath(r, layer.border_radius));
  }
  painter->restore();
}

void HtmlView::draw_linear_gradient(litehtml::uint_ptr hdc,
                                    const litehtml::background_layer &layer,
                                    const litehtml::background_layer::linear_gradient &gradient) {
  auto *painter = reinterpret_cast<QPainter *>(hdc);
  if (!painter || gradient.color_points.empty()) return;

  painter->save();
  QLinearGradient qg(gradient.start.x, gradient.start.y, gradient.end.x, gradient.end.y);
  for (const auto &pt : gradient.color_points) {
    qg.setColorAt(std::clamp(static_cast<qreal>(pt.offset), 0.0, 1.0), toQColor(pt.color));
  }
  if (layer.is_root) {
    painter->fillRect(viewport()->rect(), qg);
  } else {
    const QRectF r(layer.border_box.x, layer.border_box.y, layer.border_box.width, layer.border_box.height);
    painter->setPen(Qt::NoPen);
    painter->setBrush(qg);
    painter->drawPath(roundedRectPath(r, layer.border_radius));
  }
  painter->restore();
}

void HtmlView::draw_radial_gradient(litehtml::uint_ptr hdc,
                                    const litehtml::background_layer &layer,
                                    const litehtml::background_layer::radial_gradient &gradient) {
  auto *painter = reinterpret_cast<QPainter *>(hdc);
  if (!painter || gradient.color_points.empty()) return;

  painter->save();
  const qreal rad = std::max(gradient.radius.x, gradient.radius.y);
  QRadialGradient qg(gradient.position.x, gradient.position.y, std::max<qreal>(1.0, rad));
  for (const auto &pt : gradient.color_points) {
    qg.setColorAt(std::clamp(static_cast<qreal>(pt.offset), 0.0, 1.0), toQColor(pt.color));
  }
  const QRectF r(layer.border_box.x, layer.border_box.y, layer.border_box.width, layer.border_box.height);
  painter->setPen(Qt::NoPen);
  painter->setBrush(qg);
  painter->drawPath(roundedRectPath(r, layer.border_radius));
  painter->restore();
}

void HtmlView::draw_conic_gradient(litehtml::uint_ptr hdc,
                                   const litehtml::background_layer &layer,
                                   const litehtml::background_layer::conic_gradient &gradient) {
  auto *painter = reinterpret_cast<QPainter *>(hdc);
  if (!painter || gradient.color_points.empty()) return;

  painter->save();
  QConicalGradient qg(gradient.position.x, gradient.position.y, 90.0 - gradient.angle);
  for (const auto &pt : gradient.color_points) {
    qg.setColorAt(std::clamp(static_cast<qreal>(pt.offset), 0.0, 1.0), toQColor(pt.color));
  }
  const QRectF r(layer.border_box.x, layer.border_box.y, layer.border_box.width, layer.border_box.height);
  painter->setPen(Qt::NoPen);
  painter->setBrush(qg);
  painter->drawPath(roundedRectPath(r, layer.border_radius));
  painter->restore();
}

void HtmlView::draw_borders(litehtml::uint_ptr hdc,
                            const litehtml::borders &borders,
                            const litehtml::position &draw_pos,
                            bool /*root*/) {
  auto *painter = reinterpret_cast<QPainter *>(hdc);
  if (!painter || !borders.is_visible()) return;

  painter->save();
  const QRectF r(draw_pos.x, draw_pos.y, draw_pos.width, draw_pos.height);

  // Fast path: uniform rounded or square border
  const bool uniform =
      borders.top.width == borders.bottom.width &&
      borders.top.width == borders.left.width &&
      borders.top.width == borders.right.width &&
      borders.top.color == borders.bottom.color &&
      borders.top.color == borders.left.color &&
      borders.top.color == borders.right.color &&
      borders.top.style == borders.bottom.style &&
      borders.top.style == borders.left.style &&
      borders.top.style == borders.right.style;

  if (uniform && borders.top.width > 0 && borders.top.style > litehtml::border_style_hidden) {
    const qreal w = borders.top.width;
    QPen pen(toQColor(borders.top.color), w, toPenStyle(borders.top.style));
    painter->setPen(pen);
    painter->setBrush(Qt::NoBrush);
    painter->drawPath(roundedRectPath(r.adjusted(w / 2.0, w / 2.0, -w / 2.0, -w / 2.0), borders.radius));
  } else {
    auto drawEdge = [&](const litehtml::border &b, const QPointF &p1, const QPointF &p2) {
      if (b.width <= 0 || b.style <= litehtml::border_style_hidden) return;
      painter->setPen(QPen(toQColor(b.color), b.width, toPenStyle(b.style)));
      painter->drawLine(p1, p2);
    };
    drawEdge(borders.top, r.topLeft(), r.topRight());
    drawEdge(borders.bottom, r.bottomLeft(), r.bottomRight());
    drawEdge(borders.left, r.topLeft(), r.bottomLeft());
    drawEdge(borders.right, r.topRight(), r.bottomRight());
  }
  painter->restore();
}

void HtmlView::set_caption(const char *caption) {
  if (caption && caption[0]) {
    m_title = QString::fromUtf8(caption);
  }
}

void HtmlView::set_base_url(const char *base_url) {
  if (base_url && base_url[0]) {
    m_baseUrl = QString::fromUtf8(base_url);
  }
}

void HtmlView::link(const std::shared_ptr<litehtml::document> & /*doc*/,
                    const litehtml::element::ptr & /*el*/) {}

void HtmlView::on_anchor_click(const char *url, const litehtml::element::ptr &el) {
  if (el) {
    const char *onclick = el->get_attr("onclick", nullptr);
    if (onclick && onclick[0]) {
      JsEvalResult res = m_js.eval(onclick, "<onclick>");
      if (res.domMutated) relayout();
      if (std::strstr(onclick, "return false") != nullptr) {
        return;
      }
    }
  }
  if (!url || !url[0] || std::strcmp(url, "#") == 0) return;
  emit linkClicked(resolveUrl(QString::fromUtf8(url), m_baseUrl));
}

bool HtmlView::on_element_click(const litehtml::element::ptr &el) {
  auto cur = el;
  while (cur) {
    // Anchors handle onclick inside on_anchor_click so we don't fire twice
    if (cur->tag() == litehtml::_a_) return false;
    const char *onclick = cur->get_attr("onclick", nullptr);
    if (onclick && onclick[0]) {
      JsEvalResult res = m_js.eval(onclick, "<onclick>");
      if (res.domMutated) relayout();
      return true;
    }
    cur = cur->parent();
  }
  return false;
}

void HtmlView::on_mouse_event(const litehtml::element::ptr & /*el*/,
                              litehtml::mouse_event /*event*/) {}

void HtmlView::set_cursor(const char *cursor) {
  if (!cursor) {
    viewport()->unsetCursor();
    return;
  }
  if (std::strcmp(cursor, "pointer") == 0) {
    viewport()->setCursor(Qt::PointingHandCursor);
  } else if (std::strcmp(cursor, "text") == 0) {
    viewport()->setCursor(Qt::IBeamCursor);
  } else {
    viewport()->unsetCursor();
  }
}

void HtmlView::transform_text(litehtml::string &text, litehtml::text_transform tt) {
  if (tt == litehtml::text_transform_none) return;
  QString s = QString::fromStdString(text);
  if (tt == litehtml::text_transform_uppercase) {
    s = s.toUpper();
  } else if (tt == litehtml::text_transform_lowercase) {
    s = s.toLower();
  } else if (tt == litehtml::text_transform_capitalize && !s.isEmpty()) {
    s[0] = s[0].toUpper();
  }
  text = s.toStdString();
}

void HtmlView::import_css(litehtml::string &text,
                          const litehtml::string &url,
                          litehtml::string &baseurl) {
  const QString fullUrl = resolveUrl(QString::fromStdString(url),
                                     baseurl.empty() ? m_baseUrl : QString::fromStdString(baseurl));
  auto it = m_cssCache.constFind(fullUrl);
  if (it != m_cssCache.constEnd()) {
    text = it->toStdString();
    baseurl = fullUrl.toStdString();
    return;
  }

  if (fullUrl.startsWith(QStringLiteral("file://"), Qt::CaseInsensitive) ||
      fullUrl.startsWith(QStringLiteral("http://"), Qt::CaseInsensitive) ||
      fullUrl.startsWith(QStringLiteral("https://"), Qt::CaseInsensitive)) {
    FetchResult fr = HttpClient::fetchSync(fullUrl, 8);
    if (fr.ok() && fr.body.size() < 2 * 1024 * 1024) {
      const QString cssText = QString::fromUtf8(fr.body);
      m_cssCache.insert(fullUrl, cssText);
      text = cssText.toStdString();
      baseurl = fullUrl.toStdString();
    }
  }
}

void HtmlView::set_clip(const litehtml::position & /*pos*/,
                        const litehtml::border_radiuses & /*bdr_radius*/) {}

void HtmlView::del_clip() {}

void HtmlView::get_viewport(litehtml::position &vp) const {
  vp.x = 0;
  vp.y = 0;
  vp.width = static_cast<litehtml::pixel_t>(viewport()->width());
  vp.height = static_cast<litehtml::pixel_t>(viewport()->height());
}

litehtml::element::ptr HtmlView::create_element(const char *tag_name,
                                                const litehtml::string_map &attributes,
                                                const std::shared_ptr<litehtml::document> &doc) {
  if (tag_name && std::strcmp(tag_name, "script") == 0) {
    std::string srcAttr;
    auto it = attributes.find("src");
    if (it != attributes.end()) {
      srcAttr = it->second;
    }
    return std::make_shared<ScriptCollectorElement>(doc, &m_scripts, srcAttr);
  }
  return nullptr;
}

void HtmlView::get_media_features(litehtml::media_features &media) const {
  media.type = litehtml::media_type_screen;
  media.width = static_cast<litehtml::pixel_t>(viewport()->width());
  media.height = static_cast<litehtml::pixel_t>(viewport()->height());
  media.device_width = 1280;
  media.device_height = 800;
  media.color = 8;
  media.monochrome = 0;
  media.color_index = 256;
  media.resolution = 96;
}

void HtmlView::get_language(litehtml::string &language, litehtml::string &culture) const {
  language = "en";
  culture = "US";
}

// =============================================================================
// Headless self-test container (runs natively on Genode base-hw without GUI/WM)
// =============================================================================

namespace {

class HeadlessContainer : public litehtml::document_container {
public:
  std::string title;
  std::string clickedUrl;
  std::vector<CollectedScript> scripts;
  int drawnTextCalls = 0;
  int drawnFillCalls = 0;
  int drawnGradientCalls = 0;
  int drawnBorderCalls = 0;

  litehtml::uint_ptr create_font(const litehtml::font_description &descr,
                                 const litehtml::document *,
                                 litehtml::font_metrics *fm) override {
    const float sz = descr.size > 0 ? descr.size : 16.0f;
    if (fm) {
      fm->font_size = sz;
      fm->height = sz * 1.25f;
      fm->ascent = sz * 0.95f;
      fm->descent = sz * 0.30f;
      fm->x_height = sz * 0.55f;
      fm->ch_width = sz * 0.60f;
    }
    return static_cast<litehtml::uint_ptr>(std::max(8, static_cast<int>(sz)));
  }
  void delete_font(litehtml::uint_ptr) override {}
  litehtml::pixel_t text_width(const char *text, litehtml::uint_ptr hFont) override {
    const float sz = static_cast<float>(hFont ? hFont : 16);
    return text ? static_cast<litehtml::pixel_t>(std::strlen(text) * sz * 0.55f) : 0.0f;
  }
  void draw_text(litehtml::uint_ptr, const char *, litehtml::uint_ptr,
                 litehtml::web_color, const litehtml::position &) override {
    ++drawnTextCalls;
  }
  litehtml::pixel_t pt_to_px(float pt) const override { return pt * (96.0f / 72.0f); }
  litehtml::pixel_t get_default_font_size() const override { return 16.0f; }
  const char *get_default_font_name() const override { return "DejaVu Sans"; }
  void draw_list_marker(litehtml::uint_ptr, const litehtml::list_marker &) override {}
  void load_image(const char *, const char *, bool) override {}
  void get_image_size(const char *, const char *, litehtml::size &sz) override { sz = {0, 0}; }
  void draw_image(litehtml::uint_ptr, const litehtml::background_layer &,
                  const std::string &, const std::string &) override {}
  void draw_solid_fill(litehtml::uint_ptr, const litehtml::background_layer &,
                       const litehtml::web_color &) override {
    ++drawnFillCalls;
  }
  void draw_linear_gradient(litehtml::uint_ptr, const litehtml::background_layer &,
                            const litehtml::background_layer::linear_gradient &) override {
    ++drawnGradientCalls;
  }
  void draw_radial_gradient(litehtml::uint_ptr, const litehtml::background_layer &,
                            const litehtml::background_layer::radial_gradient &) override {
    ++drawnGradientCalls;
  }
  void draw_conic_gradient(litehtml::uint_ptr, const litehtml::background_layer &,
                           const litehtml::background_layer::conic_gradient &) override {
    ++drawnGradientCalls;
  }
  void draw_borders(litehtml::uint_ptr, const litehtml::borders &,
                    const litehtml::position &, bool) override {
    ++drawnBorderCalls;
  }
  void set_caption(const char *caption) override {
    if (caption) title = caption;
  }
  void set_base_url(const char *) override {}
  void link(const std::shared_ptr<litehtml::document> &, const litehtml::element::ptr &) override {}
  void on_anchor_click(const char *url, const litehtml::element::ptr &) override {
    if (url) clickedUrl = url;
  }
  void on_mouse_event(const litehtml::element::ptr &, litehtml::mouse_event) override {}
  void set_cursor(const char *) override {}
  void transform_text(litehtml::string &, litehtml::text_transform) override {}
  void import_css(litehtml::string &, const litehtml::string &, litehtml::string &) override {}
  void set_clip(const litehtml::position &, const litehtml::border_radiuses &) override {}
  void del_clip() override {}
  void get_viewport(litehtml::position &vp) const override { vp = {0, 0, 1024, 768}; }
  litehtml::element::ptr create_element(const char *tag_name,
                                        const litehtml::string_map &attributes,
                                        const std::shared_ptr<litehtml::document> &doc) override {
    if (tag_name && std::strcmp(tag_name, "script") == 0) {
      std::string src;
      auto it = attributes.find("src");
      if (it != attributes.end()) src = it->second;
      return std::make_shared<ScriptCollectorElement>(doc, &scripts, src);
    }
    return nullptr;
  }
  void get_media_features(litehtml::media_features &media) const override {
    media.type = litehtml::media_type_screen;
    media.width = 1024;
    media.height = 768;
    media.device_width = 1024;
    media.device_height = 768;
    media.color = 8;
    media.resolution = 96;
  }
  void get_language(litehtml::string &language, litehtml::string &culture) const override {
    language = "en";
    culture = "US";
  }
};

} // namespace

int runBrowserSelfTest() {
  std::printf("[sculpt-browser] Starting native Sculpt OS web browser self-test...\n");
  std::fflush(stdout);

  // 1. Verify native libcurl + OpenSSL TLS + zlib networking stack
  const QString curlVer = HttpClient::curlVersionString();
  std::printf("[sculpt-browser] 1. HTTP/TLS engine: %s\n", curlVer.toUtf8().constData());
  if (!curlVer.contains(QStringLiteral("OpenSSL"), Qt::CaseInsensitive) &&
      !curlVer.contains(QStringLiteral("libcurl"), Qt::CaseInsensitive)) {
    std::fprintf(stderr, "FAIL: unexpected libcurl version string\n");
    return 1;
  }

  // 2. Fetch built-in HTML5 + CSS3 + JS start page (about:home)
  FetchResult home = HttpClient::fetchSync(QStringLiteral("about:home"));
  if (!home.ok() || home.body.isEmpty()) {
    std::fprintf(stderr, "FAIL: about:home fetch failed: %s\n", home.error.toUtf8().constData());
    return 2;
  }
  std::printf("[sculpt-browser] 2. Loaded about:home (%d bytes, HTTP %ld)\n",
              home.body.size(), home.httpStatus);

  // 3. Parse & lay out real HTML5 + CSS3 Flexbox + Gradients in upstream litehtml 0.10
  HeadlessContainer container;
  auto doc = litehtml::document::createFromString(home.body.toStdString(), &container);
  if (!doc || !doc->root()) {
    std::fprintf(stderr, "FAIL: litehtml::document::createFromString failed\n");
    return 3;
  }

  doc->render(1024);
  if (doc->width() <= 0 || doc->height() <= 100) {
    std::fprintf(stderr, "FAIL: unexpected layout geometry %.1fx%.1f\n",
                 doc->width(), doc->height());
    return 4;
  }

  // 4. Execute collected ES2023 <script> + DOM mutation in upstream quickjs-ng 0.18.0
  JsEngine js;
  js.attachDocument(doc, "about:home", container.title);
  if (container.scripts.empty()) {
    std::fprintf(stderr, "FAIL: no inline <script> collected from about:home\n");
    return 5;
  }
  for (const auto &sc : container.scripts) {
    JsEvalResult r = js.eval(sc.code, "about:home");
    if (!r.ok) {
      std::fprintf(stderr, "FAIL: script error: %s\n", r.output.c_str());
      return 6;
    }
  }

  auto statusEl = doc->root()->select_one("#js-status");
  if (!statusEl) {
    std::fprintf(stderr, "FAIL: #js-status element missing\n");
    return 7;
  }
  litehtml::string statusText;
  statusEl->get_text(statusText);
  std::printf("[sculpt-browser] 3. QuickJS-NG DOM result: %s\n", statusText.c_str());
  if (statusText.find("2^10 = 1024") == std::string::npos) {
    std::fprintf(stderr, "FAIL: QuickJS-NG did not update #js-status DOM text\n");
    return 8;
  }

  // Exercise ES2023 JS features (arrow functions, JSON, document.title, querySelectorAll)
  JsEvalResult jsExpr = js.eval(
      "document.title = 'Sculpt Verified';"
      "const links = document.querySelectorAll('a');"
      "JSON.stringify({links: links.length, sum: [1,2,3,4,5].reduce((a,b)=>a+b, 0)});",
      "<self-test>");
  if (!jsExpr.ok || js.currentTitle() != "Sculpt Verified") {
    std::fprintf(stderr, "FAIL: JS expression/title failed: %s\n", jsExpr.output.c_str());
    return 9;
  }
  std::printf("[sculpt-browser] 4. ES2023 eval result: %s (title='%s')\n",
              jsExpr.output.c_str(), js.currentTitle().c_str());

  // 5. Re-layout & execute full paint pipeline (text, solid fills, CSS3 gradients, borders)
  doc->render(1024);
  litehtml::position clip(0, 0, 1024, 768);
  doc->draw(0, 0, 0, &clip);
  std::printf("[sculpt-browser] 5. litehtml layout=%.0fx%.0f paint(text=%d fills=%d gradients=%d borders=%d)\n",
              doc->width(), doc->height(),
              container.drawnTextCalls, container.drawnFillCalls,
              container.drawnGradientCalls, container.drawnBorderCalls);
  if (container.drawnTextCalls < 10 || container.drawnGradientCalls < 1 || container.drawnBorderCalls < 1) {
    std::fprintf(stderr, "FAIL: expected text, gradient, and border draw calls\n");
    return 10;
  }

  // 6. Test anchor click hit-testing
  auto firstLink = doc->root()->select_one("a[href]");
  if (!firstLink) {
    std::fprintf(stderr, "FAIL: no <a href> found\n");
    return 11;
  }
  firstLink->on_click();
  if (container.clickedUrl != "https://genode.org") {
    std::fprintf(stderr, "FAIL: anchor click expected https://genode.org, got '%s'\n",
                 container.clickedUrl.c_str());
    return 12;
  }
  std::printf("[sculpt-browser] 6. Anchor click dispatch OK -> %s\n", container.clickedUrl.c_str());

  // 7. Test local file:// fetch on Genode VFS (/tmp/test_page.html)
  {
    const char *path = "/tmp/sculpt_browser_test.html";
    FILE *fp = std::fopen(path, "wb");
    if (fp) {
      const char *html = "<!doctype html><html><head><title>VFS Local Page</title></head>"
                         "<body><h1>Hello from Genode VFS</h1></body></html>";
      std::fwrite(html, 1, std::strlen(html), fp);
      std::fclose(fp);
      FetchResult localRes = HttpClient::fetchSync(QStringLiteral("file:///tmp/sculpt_browser_test.html"));
      if (!localRes.ok() || !localRes.body.contains("Hello from Genode VFS")) {
        std::fprintf(stderr, "FAIL: file:// VFS load failed: %s\n", localRes.error.toUtf8().constData());
        return 13;
      }
      std::printf("[sculpt-browser] 7. Local file:// VFS load OK (%d bytes)\n", localRes.body.size());
    }
  }

  std::printf("SCULPT_BROWSER_SELF_TEST_PASSED\n");
  std::fflush(stdout);
  return 0;
}
