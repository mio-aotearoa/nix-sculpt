/*
 * Clean C11 Genode/Sculpt OS shims for Telegram Desktop 7.5.3's optional Rust FFI
 * libraries (tlottie, tinyasr, tinylid, tmath, tmarkdown).
 *
 * Compiled directly against the upstream headers from nixpkgs so every enum,
 * struct layout, and function signature matches upstream 100%.
 * Each library's upstream C contract explicitly supports returning NULL /
 * failure status when unavailable (e.g. tinyasr: "Every function accepts NULL
 * for its object and then does nothing... So a failed load needs no special path").
 */

#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include <tlottie/tlottie.h>
#include <tinyasr/tinyasr.h>
#include <tinylid/tinylid.h>
#include <tmath/tmath.h>
#include <tmarkdown/tmarkdown.h>

/* ---------- tlottie ---------- */

TLottieInstance *tlottie_new(const uint8_t *json_ptr, size_t json_len) {
  (void)json_ptr;
  (void)json_len;
  return NULL;
}

TLottieInstance *tlottie_new_with_options(
    const uint8_t *json_ptr,
    size_t json_len,
    uint32_t fitz_modifier,
    const TLottieLayerColorReplacement *replacements,
    size_t replacements_len,
    const TLottieColorReplacement *color_replacements,
    size_t color_replacements_len,
    uint32_t channel_order) {
  (void)json_ptr;
  (void)json_len;
  (void)fitz_modifier;
  (void)replacements;
  (void)replacements_len;
  (void)color_replacements;
  (void)color_replacements_len;
  (void)channel_order;
  return NULL;
}

void tlottie_drop(TLottieInstance *renderer) { (void)renderer; }
uint32_t tlottie_width(const TLottieInstance *renderer) { (void)renderer; return 0; }
uint32_t tlottie_height(const TLottieInstance *renderer) { (void)renderer; return 0; }
float tlottie_frame_rate(const TLottieInstance *renderer) { (void)renderer; return 0.0f; }
uint32_t tlottie_frame_count(const TLottieInstance *renderer) { (void)renderer; return 0; }

int32_t tlottie_render(
    TLottieInstance *renderer,
    float frame,
    uint32_t width,
    uint32_t height,
    uint32_t *out,
    size_t out_len,
    uint32_t antialias) {
  (void)renderer; (void)frame; (void)width; (void)height; (void)out; (void)out_len; (void)antialias;
  return TLOTTIE_ERROR_INVALID_ARGUMENT;
}

int32_t tlottie_render_with_options(
    TLottieInstance *renderer,
    float frame,
    uint32_t width,
    uint32_t height,
    uint32_t *out,
    size_t out_len,
    uint32_t antialias,
    float curve_tolerance,
    uint32_t clear) {
  (void)renderer; (void)frame; (void)width; (void)height; (void)out; (void)out_len;
  (void)antialias; (void)curve_tolerance; (void)clear;
  return TLOTTIE_ERROR_INVALID_ARGUMENT;
}

int32_t tlottie_render_alpha8(
    TLottieInstance *renderer,
    float frame,
    uint32_t width,
    uint32_t height,
    uint8_t *out,
    size_t out_len,
    uint32_t antialias) {
  (void)renderer; (void)frame; (void)width; (void)height; (void)out; (void)out_len; (void)antialias;
  return TLOTTIE_ERROR_INVALID_ARGUMENT;
}

int32_t tlottie_render_alpha8_with_options(
    TLottieInstance *renderer,
    float frame,
    uint32_t width,
    uint32_t height,
    uint8_t *out,
    size_t out_len,
    uint32_t antialias,
    float curve_tolerance,
    uint32_t clear) {
  (void)renderer; (void)frame; (void)width; (void)height; (void)out; (void)out_len;
  (void)antialias; (void)curve_tolerance; (void)clear;
  return TLOTTIE_ERROR_INVALID_ARGUMENT;
}

/* ---------- tinyasr ---------- */

uint32_t tinyasr_version(void) { return 6; }

tinyasr_models *tinyasr_load(
    const uint8_t *asr,
    size_t asr_len,
    const uint8_t *vad,
    size_t vad_len,
    char *err,
    size_t err_len) {
  (void)asr; (void)asr_len; (void)vad; (void)vad_len;
  if (err && err_len > 0) {
    const char *msg = "tinyasr unavailable on Genode";
    size_t n = strlen(msg);
    if (n >= err_len) n = err_len - 1;
    memcpy(err, msg, n);
    err[n] = '\0';
  }
  return NULL;
}

void tinyasr_free(tinyasr_models *m) { (void)m; }
uint32_t tinyasr_chunk_ms(const tinyasr_models *m) { (void)m; return 0; }
uint32_t tinyasr_lang_count(const tinyasr_models *m) { (void)m; return 0; }
const char *tinyasr_lang(const tinyasr_models *m, uint32_t i) { (void)m; (void)i; return NULL; }
void tinyasr_set_threads(tinyasr_models *m, uint32_t threads) { (void)m; (void)threads; }
void tinyasr_set_parallel_for(tinyasr_models *m, tinyasr_parallel_for fn, void *user, uint32_t threads) {
  (void)m; (void)fn; (void)user; (void)threads;
}

tinyasr_session *tinyasr_session_new(
    const tinyasr_models *m,
    const char *langs,
    const char *start_lang,
    double (*clock)(void),
    uint32_t beam) {
  (void)m; (void)langs; (void)start_lang; (void)clock; (void)beam;
  return NULL;
}

const char *tinyasr_session_push(tinyasr_session *s, const float *pcm, size_t n) {
  (void)s; (void)pcm; (void)n; return NULL;
}
const char *tinyasr_session_finish(tinyasr_session *s) { (void)s; return NULL; }
const char *tinyasr_session_lang(const tinyasr_session *s) { (void)s; return NULL; }
void tinyasr_session_free(tinyasr_session *s) { (void)s; }

tinyasr_file *tinyasr_file_new(
    const tinyasr_models *m,
    const float *pcm,
    size_t n,
    const char *langs,
    uint32_t beam) {
  (void)m; (void)pcm; (void)n; (void)langs; (void)beam;
  return NULL;
}

const char *tinyasr_file_lang(const tinyasr_file *f) { (void)f; return NULL; }
const char *tinyasr_file_next(tinyasr_file *f) { (void)f; return NULL; }
float tinyasr_file_progress(const tinyasr_file *f) { (void)f; return -1.0f; }
void tinyasr_file_free(tinyasr_file *f) { (void)f; }

/* ---------- tinylid ---------- */

TinylidModel *tinylid_load(const uint8_t *model, size_t len) { (void)model; (void)len; return NULL; }
void tinylid_free(TinylidModel *m) { (void)m; }
uint32_t tinylid_num_languages(const TinylidModel *m) { (void)m; return 0; }
const char *tinylid_language(const TinylidModel *m, uint32_t i) { (void)m; (void)i; return NULL; }

int32_t tinylid_predict(
    const TinylidModel *m,
    const float *audio,
    size_t n,
    uint32_t sample_rate,
    int32_t exact,
    float *probs_out) {
  (void)m; (void)audio; (void)n; (void)sample_rate; (void)exact; (void)probs_out;
  return -1;
}

int32_t tinylid_restrict(
    const TinylidModel *m,
    const float *probs,
    const char *langs,
    float *out) {
  (void)m; (void)probs; (void)langs; (void)out;
  return -1;
}

int32_t tinylid_log_mel(
    const TinylidModel *m,
    const float *audio,
    size_t n,
    uint32_t sample_rate,
    float *out) {
  (void)m; (void)audio; (void)n; (void)sample_rate; (void)out;
  return -1;
}

/* ---------- tmath ---------- */

struct TMathFormula {
  int32_t status;
};

static struct TMathFormula g_tmath_refused = { TMATH_REFUSED };

TMathFormula *tmath_layout(
    const uint16_t *tex,
    size_t tex_len,
    int32_t width,
    float text_size,
    float line_space,
    uint32_t foreground,
    TMathMeasureText measure,
    void *context) {
  (void)tex; (void)tex_len; (void)width; (void)text_size; (void)line_space;
  (void)foreground; (void)measure; (void)context;
  return &g_tmath_refused;
}

void tmath_free(TMathFormula *formula) { (void)formula; }
int32_t tmath_status(const TMathFormula *formula) { return formula ? formula->status : TMATH_INVALID; }

const uint8_t *tmath_error(const TMathFormula *formula, size_t *len) {
  (void)formula;
  static const uint8_t msg[] = "tmath unavailable on Genode";
  if (len) *len = sizeof(msg) - 1;
  return msg;
}

int32_t tmath_width(const TMathFormula *formula) { (void)formula; return 0; }
int32_t tmath_height(const TMathFormula *formula) { (void)formula; return 0; }
int32_t tmath_depth(const TMathFormula *formula) { (void)formula; return 0; }
float tmath_baseline(const TMathFormula *formula) { (void)formula; return 0.0f; }

void tmath_insets(const TMathFormula *formula, int32_t insets[4]) {
  (void)formula;
  if (insets) {
    insets[0] = insets[1] = insets[2] = insets[3] = 0;
  }
}

size_t tmath_op_count(const TMathFormula *formula) { (void)formula; return 0; }
int32_t tmath_op(const TMathFormula *formula, size_t index, TMathOp *op) {
  (void)formula; (void)index; (void)op; return 0;
}
const uint8_t *tmath_font_file(int32_t id, size_t *len) {
  (void)id;
  if (len) *len = 0;
  return NULL;
}

/* ---------- tmarkdown ---------- */

struct TMarkdownDocument {
  TMarkdownNode nodes[3];
  uint8_t *strings;
  size_t strings_len;
};

TMarkdownDocument *tmarkdown_parse(
    const uint8_t *data,
    size_t length,
    uint32_t options,
    uint32_t extensions,
    size_t memory_limit) {
  (void)options;
  (void)extensions;
  (void)memory_limit;

  TMarkdownDocument *doc = (TMarkdownDocument *)calloc(1, sizeof(TMarkdownDocument));
  if (!doc) return NULL;

  if (data && length > 0) {
    doc->strings = (uint8_t *)malloc(length + 1);
    if (doc->strings) {
      memcpy(doc->strings, data, length);
      doc->strings[length] = '\0';
      doc->strings_len = length;
    }
  }

  /* Minimal valid 3-node AST: DOCUMENT -> PARAGRAPH -> TEXT */
  for (int i = 0; i < 3; ++i) {
    doc->nodes[i].parent = -1;
    doc->nodes[i].first_child = -1;
    doc->nodes[i].last_child = -1;
    doc->nodes[i].prev = -1;
    doc->nodes[i].next = -1;
    doc->nodes[i].footnote_definition = -1;
  }

  doc->nodes[0].type = TMARKDOWN_NODE_DOCUMENT;
  doc->nodes[0].first_child = 1;
  doc->nodes[0].last_child = 1;

  doc->nodes[1].type = TMARKDOWN_NODE_PARAGRAPH;
  doc->nodes[1].parent = 0;
  doc->nodes[1].first_child = 2;
  doc->nodes[1].last_child = 2;

  doc->nodes[2].type = TMARKDOWN_NODE_TEXT;
  doc->nodes[2].parent = 1;
  doc->nodes[2].literal.offset = 0;
  doc->nodes[2].literal.length = (uint32_t)doc->strings_len;

  return doc;
}

void tmarkdown_free(TMarkdownDocument *document) {
  if (!document) return;
  free(document->strings);
  free(document);
}

int32_t tmarkdown_status(const TMarkdownDocument *document) {
  return document ? 0 : -1;
}

const TMarkdownNode *tmarkdown_nodes(const TMarkdownDocument *document, size_t *count) {
  if (!document) {
    if (count) *count = 0;
    return NULL;
  }
  if (count) *count = 3;
  return document->nodes;
}

const uint8_t *tmarkdown_strings(const TMarkdownDocument *document, size_t *length) {
  if (!document) {
    if (length) *length = 0;
    return NULL;
  }
  if (length) *length = document->strings_len;
  return document->strings ? document->strings : (const uint8_t *)"";
}
