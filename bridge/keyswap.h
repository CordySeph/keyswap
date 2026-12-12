#ifndef KEYSWAP_H
#define KEYSWAP_H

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

#endif
