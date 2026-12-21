APP_NAME = Lucid
BUNDLE = $(APP_NAME).app
CONTENTS = $(BUNDLE)/Contents
MACOS = $(CONTENTS)/MacOS
SRCS = main.m Syntax.m FileTree.m EditorView.m MainWindow.m

CC = clang
CFLAGS = -fobjc-arc -O2 -Wall
FRAMEWORKS = -framework Cocoa

all: $(BUNDLE)

$(BUNDLE): $(SRCS)
	mkdir -p $(MACOS)
	$(CC) $(CFLAGS) $(FRAMEWORKS) $(SRCS) -o $(MACOS)/$(APP_NAME)
	printf '<?xml version="1.0" encoding="UTF-8"?>\n\
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://apple.com">\n\
<plist version="1.0">\n\
<dict>\n\
	<key>CFBundleExecutable</key><string>$(APP_NAME)</string>\n\
	<key>CFBundleIdentifier</key><string>com.solidspoon.Lucid</string>\n\
	<key>CFBundleName</key><string>$(APP_NAME)</string>\n\
	<key>CFBundlePackageType</key><string>APPL</string>\n\
	<key>CFBundleVersion</key><string>0.2.0</string>\n\
	<key>NSHighResolutionCapable</key><true/>\n\
	<key>CFBundleDocumentTypes</key>\n\
	<array>\n\
		<dict>\n\
			<key>CFBundleTypeExtensions</key>\n\
			<array><string>m</string><string>h</string><string>mm</string><string>c</string></array>\n\
			<key>CFBundleTypeName</key><string>Objective-C Source</string>\n\
			<key>CFBundleTypeRole</key><string>Editor</string>\n\
		</dict>\n\
	</array>\n\
</dict>\n\
</plist>\n' > $(CONTENTS)/Info.plist

install: all
	sudo mkdir -p /usr/local/bin
	printf '#!/bin/sh\nif [ -n "$$1" ]; then\n  TARGET=$$(cd "$$(dirname "$$1")" 2>/dev/null && pwd)/$$(basename "$$1")\n  open -a "$(PWD)/$(BUNDLE)" --args "$$TARGET"\nelse\n  open -a "$(PWD)/$(BUNDLE)"\nfi\n' | sudo tee /usr/local/bin/lc > /dev/null
	sudo chmod +x /usr/local/bin/lc

run: all
	open $(BUNDLE) --args "$(PWD)"

clean:
	rm -rf $(BUNDLE)
