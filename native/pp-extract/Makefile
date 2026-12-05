CFLAGS ?= -O2
LDLIBS += -lz -lbz2

pp-extract: pp-extract.c
	$(CC) $(CPPFLAGS) $(CFLAGS) -std=c99 -Wall -Wextra $(LDFLAGS) -o $@ $< $(LDLIBS)

.PHONY: clean
clean:
	$(RM) pp-extract
