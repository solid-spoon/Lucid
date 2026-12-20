#import <Cocoa/Cocoa.h>
#import "Syntax.h"

@interface LucidTextView : NSTextView
@end

@implementation LucidTextView

- (void)insertNewline:(id)sender {
    NSString *text = self.string;
    NSUInteger cursor = self.selectedRange.location;
    NSRange lineRange = [text lineRangeForRange:NSMakeRange(cursor, 0)];
    NSString *line = [text substringWithRange:NSMakeRange(lineRange.location, cursor - lineRange.location)];

    NSMutableString *indent = [NSMutableString string];
    for (NSUInteger i = 0; i < line.length; i++) {
        unichar c = [line characterAtIndex:i];
        if (c == ' ' || c == '\t') [indent appendFormat:@"%C", c];
        else break;
    }

    NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([trimmed hasSuffix:@"{"]) [indent appendString:@"    "];

    [super insertNewline:sender];
    if (indent.length > 0) [self insertText:indent replacementRange:self.selectedRange];
}

@end

@interface LucidApp : NSObject <NSApplicationDelegate, NSTextViewDelegate>
@property (strong) NSWindow *window;
@property (strong) LucidTextView *editor;
@property (strong) NSTextField *statusBar;
@property (strong) NSURL *fileURL;
@end

@implementation LucidApp

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [self buildMenu];

    NSRect frame = NSMakeRect(0, 0, 920, 640);
    self.window = [[NSWindow alloc]
        initWithContentRect:frame
                  styleMask:(NSWindowStyleMaskTitled |
                             NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable |
                             NSWindowStyleMaskResizable |
                             NSWindowStyleMaskFullSizeContentView)
                    backing:NSBackingStoreBuffered
                      defer:NO];

    self.window.title = @"Lucid — Untitled";
    self.window.titlebarAppearsTransparent = YES;
    self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.window.backgroundColor = [NSColor colorWithRed:0.11 green:0.12 blue:0.14 alpha:1.0];

    NSView *root = self.window.contentView;
    CGFloat topInset = 28.0;
    CGFloat statusH = 26.0;

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, statusH, frame.size.width, frame.size.height - topInset - statusH)];
    scroll.hasVerticalScroller = YES;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.drawsBackground = NO;

    self.editor = [[LucidTextView alloc] initWithFrame:scroll.bounds];
    self.editor.autoresizingMask = NSViewWidthSizable;
    self.editor.delegate = self;
    self.editor.richText = NO;
    self.editor.usesFindBar = YES;
    self.editor.font = [NSFont monospacedSystemFontOfSize:14.0 weight:NSFontWeightRegular];
    self.editor.backgroundColor = [NSColor colorWithRed:0.11 green:0.12 blue:0.14 alpha:1.0];
    self.editor.textColor = [NSColor colorWithRed:0.86 green:0.88 blue:0.91 alpha:1.0];
    self.editor.insertionPointColor = [NSColor systemCyanColor];
    self.editor.textContainerInset = NSMakeSize(16, 14);

    self.editor.automaticQuoteSubstitutionEnabled = NO;
    self.editor.automaticDashSubstitutionEnabled = NO;
    self.editor.automaticTextReplacementEnabled = NO;
    self.editor.automaticSpellingCorrectionEnabled = NO;
    self.editor.continuousSpellCheckingEnabled = NO;

    scroll.documentView = self.editor;
    [root addSubview:scroll];

    self.statusBar = [NSTextField labelWithString:@"  Lucid v0.1 | Objective-C | Cmd+R: Build & Run"];
    self.statusBar.frame = NSMakeRect(0, 0, frame.size.width, statusH);
    self.statusBar.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    self.statusBar.font = [NSFont monospacedSystemFontOfSize:11.5 weight:NSFontWeightMedium];
    self.statusBar.textColor = [NSColor secondaryLabelColor];
    self.statusBar.backgroundColor = [NSColor colorWithRed:0.08 green:0.09 blue:0.11 alpha:1.0];
    self.statusBar.drawsBackground = YES;
    [root addSubview:self.statusBar];

    NSArray<NSString *> *args = [[NSProcessInfo processInfo] arguments];
    if (args.count > 1) {
        [self openURL:[NSURL fileURLWithPath:args[1]]];
    }

    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:self.editor];
    [NSApp activate];
}

- (BOOL)application:(NSApplication *)sender openFile:(NSString *)filename {
    [self openURL:[NSURL fileURLWithPath:filename]];
    return YES;
}

- (void)buildMenu {
    NSMenu *mainMenu = [[NSMenu alloc] init];

    NSMenuItem *fileItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:fileItem];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
    [fileMenu addItemWithTitle:@"New" action:@selector(newDoc:) keyEquivalent:@"n"];
    [fileMenu addItemWithTitle:@"Open…" action:@selector(openDoc:) keyEquivalent:@"o"];
    [fileMenu addItemWithTitle:@"Save" action:@selector(saveDoc:) keyEquivalent:@"s"];
    [fileMenu addItem:[NSMenuItem separatorItem]];
    [fileMenu addItemWithTitle:@"Quit Lucid" action:@selector(terminate:) keyEquivalent:@"q"];
    [fileItem setSubmenu:fileMenu];

    NSMenuItem *editItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:editItem];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [editMenu addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
    [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [editMenu addItemWithTitle:@"Find…" action:@selector(performFindPanelAction:) keyEquivalent:@"f"];
    [editItem setSubmenu:editMenu];

    NSMenuItem *runItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:runItem];
    NSMenu *runMenu = [[NSMenu alloc] initWithTitle:@"Run"];
    [runMenu addItemWithTitle:@"Build & Run (Obj-C)" action:@selector(buildAndRun:) keyEquivalent:@"r"];
    [runItem setSubmenu:runMenu];

    [NSApp setMainMenu:mainMenu];
}

- (void)newDoc:(id)sender {
    self.fileURL = nil;
    self.editor.string = @"#import <Foundation/Foundation.h>\n\nint main(int argc, const char *argv[]) {\n    @autoreleasepool {\n        NSLog(@\"Hello from Lucid!\");\n    }\n    return 0;\n}\n";
    self.window.title = @"Lucid — Untitled.m";
    [Syntax highlight:self.editor.textStorage];
    [self updateStatus:nil];
}

- (void)openDoc:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    if ([panel runModal] == NSModalResponseOK) [self openURL:panel.URL];
}

- (void)openURL:(NSURL *)url {
    NSString *text = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
    if (text) {
        self.fileURL = url;
        self.editor.string = text;
        self.window.title = [NSString stringWithFormat:@"Lucid — %@", url.lastPathComponent];
        [Syntax highlight:self.editor.textStorage];
        [self updateStatus:nil];
    }
}

- (void)saveDoc:(id)sender {
    if (self.fileURL) {
        [self.editor.string writeToURL:self.fileURL atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [self updateStatus:@"Saved"];
        return;
    }
    NSSavePanel *panel = [NSSavePanel savePanel];
    if ([panel runModal] == NSModalResponseOK) {
        self.fileURL = panel.URL;
        [self.editor.string writeToURL:panel.URL atomically:YES encoding:NSUTF8StringEncoding error:nil];
        self.window.title = [NSString stringWithFormat:@"Lucid — %@", panel.URL.lastPathComponent];
        [self updateStatus:@"Saved"];
    }
}

- (void)buildAndRun:(id)sender {
    [self saveDoc:nil];
    if (!self.fileURL) return;

    [self updateStatus:@"Building..."];
    NSURL *target = self.fileURL;

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSTask *task = [[NSTask alloc] init];
        task.launchPath = @"/bin/zsh";
        NSString *cmd = [NSString stringWithFormat:@"clang -fobjc-arc -framework Cocoa \"%@\" -o /tmp/lucid_run 2>&1 && /tmp/lucid_run 2>&1", target.path];
        task.arguments = @[@"-c", cmd];

        NSPipe *pipe = [NSPipe pipe];
        task.standardOutput = pipe;
        task.standardError = pipe;

        [task launch];
        NSData *data = [[pipe fileHandleForReading] readDataToEndOfFile];
        [task waitUntilExit];

        NSString *out = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
        NSString *clean = [[out stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
                           stringByReplacingOccurrencesOfString:@"\n" withString:@" | "];
        int code = task.terminationStatus;

        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *msg = [NSString stringWithFormat:@"[Exit %d] %@", code, (clean.length > 0 ? clean : @"OK")];
            [self updateStatus:msg];
        });
    });
}

- (void)textDidChange:(NSNotification *)notification {
    [Syntax highlight:self.editor.textStorage];
    [self updateStatus:nil];
}

- (void)updateStatus:(NSString *)extra {
    NSString *name = self.fileURL ? self.fileURL.lastPathComponent : @"Untitled";
    NSUInteger lines = [[self.editor.string componentsSeparatedByString:@"\n"] count];
    if (extra) {
        self.statusBar.stringValue = [NSString stringWithFormat:@"  %@  |  Lines: %lu  |  %@", name, (unsigned long)lines, extra];
    } else {
        self.statusBar.stringValue = [NSString stringWithFormat:@"  %@  |  Lines: %lu  |  Cmd+R: Build & Run", name, (unsigned long)lines];
    }
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        LucidApp *app = [[LucidApp alloc] init];
	[NSApp setDelegate:app];
	[NSApp run];
	}
	return 0;
}
