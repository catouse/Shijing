#pragma once
#include <stdint.h>
typedef struct SJModel SJModel;
SJModel *sj_open(const char *images, const char *text, char *error);
void sj_close(SJModel *s);
int sj_image(SJModel *s, const uint8_t *rgba, float *out, char *error);
int sj_text(SJModel *s, const int64_t *tokens, int count, float *out, char *error);
