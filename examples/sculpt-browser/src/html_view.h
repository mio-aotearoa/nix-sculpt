#pragma once

#include "http_client.h"
#include "js_engine.h"

#include <QAbstractScrollArea>
#include <QHash>
#include <QImage>
#include <QSet>
#include <QString>

#include <litehtml.h>

#include <memory>
#include <string>
#include <vector>

struct CollectedScript {
  std::string src;
  std::string code;
};

class HtmlView : public QAbstractScrollArea, public litehtml::document_container {
  Q_OBJECT

public:
  explicit HtmlView(QWidget *parent = nullptr);
  ~HtmlView() override;

  void setHtml(const QString &html, const QString &baseUrl);
  QString baseUrl() const { return m_baseUrl; }
  QString pageTitle() const { return m_title; }
  QString rawHtml() const { return m_rawHtml; }

  double zoomFactor() const { return m_zoom; }
  void setZoomFactor(double zoom);

  JsEngine *jsEngine() { return &m_js; }
  JsEvalResult evalScript(const QString &code);

signals:
  void linkClicked(const QString &url);
  void linkHovered(const QString &url);
  void titleChanged(const QString &title);
  void jsConsoleMessage(const QString &level, const QString &message);

protected:
  void paintEvent(QPaintEvent *event) override;
  void resizeEvent(QResizeEvent *event) override;
  void mouseMoveEvent(QMouseEvent *event) override;
  void mousePressEvent(QMouseEvent *event) override;
  void mouseReleaseEvent(QMouseEvent *event) override;
  void leaveEvent(QEvent *event) override;

  // litehtml::document_container interface
  litehtml::uint_ptr create_font(const litehtml::font_description &descr,
                                 const litehtml::document *doc,
                                 litehtml::font_metrics *fm) override;
  void delete_font(litehtml::uint_ptr hFont) override;
  litehtml::pixel_t text_width(const char *text, litehtml::uint_ptr hFont) override;
  void draw_text(litehtml::uint_ptr hdc,
                 const char *text,
                 litehtml::uint_ptr hFont,
                 litehtml::web_color color,
                 const litehtml::position &pos) override;
  litehtml::pixel_t pt_to_px(float pt) const override;
  litehtml::pixel_t get_default_font_size() const override;
  const char *get_default_font_name() const override;
  void draw_list_marker(litehtml::uint_ptr hdc, const litehtml::list_marker &marker) override;
  void load_image(const char *src, const char *baseurl, bool redraw_on_ready) override;
  void get_image_size(const char *src, const char *baseurl, litehtml::size &sz) override;
  void draw_image(litehtml::uint_ptr hdc,
                  const litehtml::background_layer &layer,
                  const std::string &url,
                  const std::string &base_url) override;
  void draw_solid_fill(litehtml::uint_ptr hdc,
                       const litehtml::background_layer &layer,
                       const litehtml::web_color &color) override;
  void draw_linear_gradient(litehtml::uint_ptr hdc,
                            const litehtml::background_layer &layer,
                            const litehtml::background_layer::linear_gradient &gradient) override;
  void draw_radial_gradient(litehtml::uint_ptr hdc,
                            const litehtml::background_layer &layer,
                            const litehtml::background_layer::radial_gradient &gradient) override;
  void draw_conic_gradient(litehtml::uint_ptr hdc,
                           const litehtml::background_layer &layer,
                           const litehtml::background_layer::conic_gradient &gradient) override;
  void draw_borders(litehtml::uint_ptr hdc,
                    const litehtml::borders &borders,
                    const litehtml::position &draw_pos,
                    bool root) override;
  void set_caption(const char *caption) override;
  void set_base_url(const char *base_url) override;
  void link(const std::shared_ptr<litehtml::document> &doc,
            const litehtml::element::ptr &el) override;
  void on_anchor_click(const char *url, const litehtml::element::ptr &el) override;
  bool on_element_click(const litehtml::element::ptr &el) override;
  void on_mouse_event(const litehtml::element::ptr &el, litehtml::mouse_event event) override;
  void set_cursor(const char *cursor) override;
  void transform_text(litehtml::string &text, litehtml::text_transform tt) override;
  void import_css(litehtml::string &text,
                  const litehtml::string &url,
                  litehtml::string &baseurl) override;
  void set_clip(const litehtml::position &pos,
                const litehtml::border_radiuses &bdr_radius) override;
  void del_clip() override;
  void get_viewport(litehtml::position &viewport) const override;
  litehtml::element::ptr create_element(const char *tag_name,
                                        const litehtml::string_map &attributes,
                                        const std::shared_ptr<litehtml::document> &doc) override;
  void get_media_features(litehtml::media_features &media) const override;
  void get_language(litehtml::string &language, litehtml::string &culture) const override;

private slots:
  void onResourceFetched(int requestId, const FetchResult &res);

private:
  QString resolveUrl(const QString &url, const QString &base) const;
  void relayout();
  void updateScrollBars();
  void runCollectedScripts();

  std::shared_ptr<litehtml::document> m_doc;
  JsEngine m_js;
  AsyncFetcher *m_resFetcher = nullptr;

  QString m_baseUrl;
  QString m_title;
  QString m_rawHtml;
  QString m_hoveredHref;
  double m_zoom = 1.0;

  QHash<QString, QImage> m_images;
  QSet<QString> m_pendingImages;
  QHash<int, QString> m_imageRequests;
  QHash<QString, QString> m_cssCache;

  std::vector<CollectedScript> m_scripts;
};

// Headless HTML5/CSS3 + QuickJS-NG + libcurl self-test (runs without GUI/WM)
int runBrowserSelfTest();
