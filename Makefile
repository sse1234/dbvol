APP      := build/dbvol.app
DEST     := $(HOME)/Applications/dbvol.app
LABEL    := com.github.sse1234.dbvol
AGENT    := $(HOME)/Library/LaunchAgents/$(LABEL).plist

.PHONY: all build test app install uninstall status log clean

all: app

build:
	swift build -c release

test:
	swift test

app: build
	rm -rf build/dbvol.app
	mkdir -p $(APP)/Contents/MacOS
	cp Support/Info.plist $(APP)/Contents/Info.plist
	cp .build/release/dbvol $(APP)/Contents/MacOS/dbvol
	codesign --force --sign - --identifier $(LABEL) $(APP)

install: app
	-launchctl bootout gui/$$(id -u)/$(LABEL) 2>/dev/null
	mkdir -p $(HOME)/Applications $(HOME)/Library/LaunchAgents
	rm -rf $(HOME)/Applications/dbvol.app
	cp -R $(APP) $(DEST)
	sed 's|__APP__|$(DEST)|' Support/$(LABEL).plist > $(AGENT)
	launchctl bootstrap gui/$$(id -u) $(AGENT)
	@echo "Installed. On first start, allow dbvol under System Settings › Privacy & Security › Accessibility."

uninstall:
	-launchctl bootout gui/$$(id -u)/$(LABEL) 2>/dev/null
	rm -f $(AGENT)
	rm -rf $(HOME)/Applications/dbvol.app

status: build
	.build/release/dbvol status

log:
	tail -f /tmp/dbvol.log

clean:
	rm -rf .build build
