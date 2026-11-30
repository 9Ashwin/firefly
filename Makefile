.PHONY: test build install release uninstall clean

test:
	swift run FireflySelfTest

build:
	swift build -c release --product Firefly

install:
	bash scripts/install.sh

release:
	bash scripts/package-release.sh

uninstall:
	-pkill -x Firefly
	rm -rf /Applications/Firefly.app

clean:
	swift package clean
	rm -rf dist
