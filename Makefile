APP_NAME = Lucid
BUNDLE = $(APP_NAME).app
CONTENTS = $(BUNDLE)/Contents
MACOS = $(CONTENTS)/MacOS
RESOURCES = $(CONTENTS)/Resources
APP_EXECUTABLE = $(MACOS)/$(APP_NAME)
SYNTAX_RESOURCE_STAMP = $(RESOURCES)/Syntaxes/.stamp
INFO_PLIST = $(CONTENTS)/Info.plist

SRCS = src/main.m \
       src/Syntax/Syntax.m \
       src/Syntax/LucidSyntax.m \
       src/Syntax/LucidHighlighter.m \
       src/UI/FileTree.m \
       src/UI/EditorView.m \
       src/UI/MainWindow.m
HEADERS = $(wildcard src/Syntax/*.h src/UI/*.h)
SYNTAX_FILES = $(wildcard Resources/Syntaxes/*.lucid-syntax)
INCLUDES = -Isrc/Syntax -Isrc/UI

CC = clang
CFLAGS = -fobjc-arc -O2 -Wall -mmacosx-version-min=11.0
FRAMEWORKS = -framework Cocoa

.PHONY: all install run clean

all: $(APP_EXECUTABLE) $(SYNTAX_RESOURCE_STAMP) $(INFO_PLIST)

$(MACOS) $(RESOURCES)/Syntaxes $(CONTENTS):
	mkdir -p $@

$(APP_EXECUTABLE): $(SRCS) $(HEADERS) Makefile | $(MACOS)
	$(CC) $(CFLAGS) $(INCLUDES) $(FRAMEWORKS) $(SRCS) -o $@

$(SYNTAX_RESOURCE_STAMP): $(SYNTAX_FILES) Resources/Syntaxes | $(RESOURCES)/Syntaxes
	rm -f $(RESOURCES)/Syntaxes/*.lucid-syntax
	cp $(SYNTAX_FILES) $(RESOURCES)/Syntaxes/
	touch $@

$(INFO_PLIST): Makefile | $(CONTENTS)
	printf '<?xml version="1.0" encoding="UTF-8"?>\n\
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n\
<plist version="1.0">\n\
<dict>\n\
	<key>CFBundleExecutable</key><string>$(APP_NAME)</string>\n\
	<key>CFBundleIdentifier</key><string>com.solidspoon.Lucid</string>\n\
	<key>CFBundleName</key><string>$(APP_NAME)</string>\n\
	<key>CFBundlePackageType</key><string>APPL</string>\n\
	<key>CFBundleShortVersionString</key><string>0.3.0</string>\n\
	<key>CFBundleVersion</key><string>0.3.0</string>\n\
	<key>LSMinimumSystemVersion</key><string>11.0</string>\n\
	<key>NSHighResolutionCapable</key><true/>\n\
	<key>CFBundleDocumentTypes</key>\n\
	<array>\n\
		<dict>\n\
			<key>CFBundleTypeExtensions</key>\n\
			<array><string>c</string><string>h</string><string>cpp</string><string>cc</string><string>cxx</string><string>c++</string><string>hpp</string><string>hh</string><string>hxx</string><string>ipp</string><string>tpp</string><string>m</string><string>mm</string><string>md</string><string>markdown</string><string>mdown</string><string>mkd</string><string>yaml</string><string>yml</string><string>mak</string><string>mk</string><string>txt</string><string>log</string><string>text</string><string>gitconfig</string><string>gitmodules</string></array>\n\
			<key>CFBundleTypeName</key><string>Source and Text File</string>\n\
			<key>CFBundleTypeRole</key><string>Editor</string>\n\
		</dict>\n\
	</array>\n\
</dict>\n\
</plist>\n' > $@

install: all
	sudo mkdir -p /usr/local/bin
	printf '#!/bin/sh\nif [ -n "$$1" ]; then\n  TARGET=$$(cd "$$(dirname "$$1")" 2>/dev/null && pwd)/$$(basename "$$1")\n  open -a "$(PWD)/$(BUNDLE)" --args "$$TARGET"\nelse\n  open -a "$(PWD)/$(BUNDLE)"\nfi\n' | sudo tee /usr/local/bin/lc > /dev/null
	sudo chmod +x /usr/local/bin/lc

run: all
	open $(BUNDLE) --args "$(PWD)"

clean:
	rm -rf $(BUNDLE)
