#ifndef KEYSWAP_H
#define KEYSWAP_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct KsState KsState;

KsState *keyswap_new(void);
void keyswap_free(KsState *s);
void keyswap_set_mode(KsState *s, int mode);
int keyswap_get_mode(const KsState *s);
int keyswap_toggle(KsState *s);
/* Set Thai layout: 0 = Kedmanee, 1 = Pattachote. */
void keyswap_set_layout(KsState *s, int layout);
uint32_t keyswap_map(const KsState *s, uint32_t codepoint);
/* Explicit direction: 1 = EN->TH, 2 = TH->EN. Independent of current mode. */
uint32_t keyswap_map_dir(int dir, uint32_t codepoint);

/* Free any C string returned by keyswap_* functions. */
void keyswap_str_free(char *s);

/* Pure-Rust Thai orthographic validation. */
bool keyswap_is_valid_thai_orthography(const char *utf8);

/* TypedBuffer operations on KsState. */
void keyswap_buf_push(KsState *s, const char *utf8);
void keyswap_buf_backspace(KsState *s);
void keyswap_buf_clear(KsState *s);
size_t keyswap_buf_len(const KsState *s);
char *keyswap_buf_text(const KsState *s);
void keyswap_buf_replace(KsState *s, const char *utf8);
void keyswap_buf_record_auto(KsState *s, const char *original, const char *converted, int dir);
/* Returns revert direction (1 = EN->TH, 2 = TH->EN) if undo applies, else 0. */
int keyswap_buf_take_auto_undo(KsState *s, char **out_restored, char **out_original);

/* Compute minimal edit diff: returns delete_chars and allocates *out_insert. */
size_t keyswap_compute_diff(const char *old_utf8, const char *new_utf8, char **out_insert);

/* Cross-platform auto-correct suggestion: returns 1 (EN->TH), 2 (TH->EN), or 0 (none). */
int keyswap_suggest_auto_correct(const KsState *s, const char *word_utf8, char **out_converted);

/* Convert text using cross-platform detection (dir: 1 = EN->TH, 2 = TH->EN, 0 = auto). */
char *keyswap_convert_text(const KsState *s, const char *text_utf8, int dir);

#endif
