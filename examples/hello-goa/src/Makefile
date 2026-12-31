# Minimal Goa project targeting Sculpt OS 26.10 (HID runtime format)
# Goa passes CC, CFLAGS, CPPFLAGS, and Genode linker specs on the make command line.

all: hello_goa

hello_goa: main.c
	$(CC) $(CPPFLAGS) $(CFLAGS) -o $@ $<

clean:
	rm -f hello_goa
