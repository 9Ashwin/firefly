.PHONY: test build install uninstall clean

test:
	swift run AgyQuotaSelfTest

build:
	swift build -c release --product AgyQuota

install:
	bash scripts/install.sh

uninstall:
	-pkill -x AgyQuota
	rm -rf /Applications/AgyQuota.app

clean:
	swift package clean
