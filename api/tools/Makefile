# Builds jample_tempo (the C port of script/aubio_tempo.py) against libaubio.
#   Debian/Ubuntu: apt-get install build-essential pkg-config libaubio-dev
#   macOS:         brew install aubio pkg-config
#   make -C tools            # -> tools/jample_tempo
# Track#detect_tempo uses it when JAMPLE_TEMPO_CMD is set to the binary's path.
CC ?= cc
CFLAGS ?= -O2 -Wall
AUBIO_CFLAGS := $(shell pkg-config --cflags aubio)
AUBIO_LIBS := $(shell pkg-config --libs aubio)

jample_tempo: jample_tempo.c
	$(CC) $(CFLAGS) $(AUBIO_CFLAGS) -o $@ $< $(AUBIO_LIBS) -lm

clean:
	rm -f jample_tempo

.PHONY: clean
