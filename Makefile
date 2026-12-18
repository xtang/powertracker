BIN := .build/release/powertracker
ARGS ?=

.PHONY: build install uninstall now report clean

build:
	swift build -c release

install: build
	$(BIN) install $(ARGS)

uninstall:
	$(BIN) uninstall

now: build
	$(BIN) now

report: build
	$(BIN) report $(ARGS)

clean:
	rm -rf .build
