/*
 * jample_tempo: beat times and beat-tracking confidence for one audio file, for
 * Track#detect_tempo. A C port of script/aubio_tempo.py, so the Mac app needs no Python.
 *
 * Usage: jample_tempo PATH
 *
 * Prints JSON: {"beats": ["1.234567", ...], "confidence": 1.23}
 * Same tracker and settings as the script and the aubiotrack CLI (method "default",
 * buffer 1024, hop 512). "confidence" is the mean of aubio's per-frame confidence, rounded
 * to 4 decimals. Exits 1 with a message on stderr if the file can't be opened.
 *
 * Build: see tools/Makefile (needs libaubio).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <aubio/aubio.h>

#define WIN 1024
#define HOP 512

/* Prints a rounded-to-4-decimals number the way Python prints round(x, 4): shortest form,
 * at least one digit after the point (0.0, 0.04, 0.1234). */
static void print_confidence(double x) {
  char buf[64];
  snprintf(buf, sizeof buf, "%.4f", x);
  char *end = buf + strlen(buf) - 1;
  while (end > buf && *end == '0' && end[-1] != '.') *end-- = '\0';
  if (strcmp(buf, "-0.0") == 0) strcpy(buf, "0.0");
  fputs(buf, stdout);
}

int main(int argc, char **argv) {
  if (argc != 2) {
    fputs("usage: jample_tempo PATH\n", stderr);
    return 1;
  }
  const char *path = argv[1];

  aubio_source_t *src = new_aubio_source(path, 0, HOP);
  if (!src) {
    fprintf(stderr, "jample_tempo: cannot open %s\n", path);
    return 1;
  }
  uint_t samplerate = aubio_source_get_samplerate(src);
  aubio_tempo_t *tracker = new_aubio_tempo("default", WIN, HOP, samplerate);
  if (!tracker) {
    fprintf(stderr, "jample_tempo: cannot create tempo tracker for %s\n", path);
    del_aubio_source(src);
    return 1;
  }
  fvec_t *samples = new_fvec(HOP);
  fvec_t *out = new_fvec(1);

  double total = 0.0;
  unsigned long frames = 0;
  int first = 1;
  uint_t read = 0;

  fputs("{\"beats\": [", stdout);
  do {
    aubio_source_do(src, samples, &read);
    aubio_tempo_do(tracker, samples, out);
    if (out->data[0] != 0) {
      printf(first ? "\"%.6f\"" : ", \"%.6f\"", (double)aubio_tempo_get_last_s(tracker));
      first = 0;
    }
    total += (double)aubio_tempo_get_confidence(tracker);
    frames++;
  } while (read == HOP);
  fputs("], \"confidence\": ", stdout);
  print_confidence(frames ? total / frames : 0.0);
  fputs("}\n", stdout);

  del_fvec(out);
  del_fvec(samples);
  del_aubio_tempo(tracker);
  del_aubio_source(src);
  aubio_cleanup();
  return 0;
}
