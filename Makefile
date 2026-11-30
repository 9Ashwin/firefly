.PHONY: test build install release uninstall clean

test:
	swift run AgyQuotaSelfTest

build:
	swift build -c release --product AgyQuota

install:
	bash scripts/install.sh

release:
	bash scripts/package-release.sh

uninstall:
	-pkill -x AgyQuota
	rm -rf /Applications/AgyQuota.app

clean:
	swift package clean
	rm -rf dist
