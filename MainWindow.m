#import "MainWindow.h"
#import "FileTree.h"
#import "EditorView.h"

@interface LucidSplitView : NSSplitView
@end

@implementation LucidSplitView

- (NSColor *)dividerColor {
    return [NSColor colorWithRed:0.17 green:0.19 blue:0.22 alpha:1.0];
}

@end

@interface MainWindow ()

@property (nonatomic, strong) LucidSplitView *splitView;
@property (nonatomic, strong) FileTree *fileTree;
@property (nonatomic, strong) EditorView *editorView;
@property (nonatomic, strong) NSURL *fileURL;

@end

@implementation MainWindow

- (instancetype)init {
    NSRect frame = NSMakeRect(0, 0, 980, 640);
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:frame
                  styleMask:(NSWindowStyleMaskTitled |
                             NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable |
                             NSWindowStyleMaskResizable)
                    backing:NSBackingStoreBuffered
                      defer:NO];

    window.title = @"Lucid — Untitled";
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    window.backgroundColor = [NSColor colorWithRed:0.11 green:0.12 blue:0.14 alpha:1.0];

    self = [super initWithWindow:window];
    if (self) {
        [self setupUI];
        [window center];
    }
    return self;
}

- (void)setupUI {
    NSView *root = self.window.contentView;

    self.splitView = [[LucidSplitView alloc] initWithFrame:root.bounds];
    self.splitView.vertical = YES;
    self.splitView.dividerStyle = NSSplitViewDividerStyleThin;
    self.splitView.delegate = self;
    self.splitView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    self.fileTree = [[FileTree alloc]
        initWithFrame:NSMakeRect(0, 0, 220.0, root.bounds.size.height)];
    self.fileTree.hidden = YES;

    __weak typeof(self) weakSelf = self;
    self.fileTree.onFileSelect = ^(NSURL *selectedURL) {
        [weakSelf openFileAtURL:selectedURL];
    };

    NSView *editorPane = [[NSView alloc] initWithFrame:root.bounds];
    editorPane.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    self.editorView = [[EditorView alloc] initWithFrame:editorPane.bounds];
    self.editorView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [editorPane addSubview:self.editorView];

    [self.splitView addSubview:self.fileTree];
    [self.splitView addSubview:editorPane];
    [self.splitView setHoldingPriority:NSLayoutPriorityDefaultHigh
                        forSubviewAtIndex:0];

    [root addSubview:self.splitView];
}

- (void)toggleSidebar:(id)sender {
    if (self.fileTree.hidden) {
        if (!self.fileTree.rootURL) {
            NSURL *directoryURL = self.fileURL
                ? self.fileURL.URLByDeletingLastPathComponent
                : [NSURL fileURLWithPath:
                      [[NSFileManager defaultManager] currentDirectoryPath]];

            [self.fileTree loadDirectory:directoryURL];
        }

        self.fileTree.hidden = NO;
        [self.splitView setPosition:220.0 ofDividerAtIndex:0];
    } else {
        self.fileTree.hidden = YES;
    }

    [self.splitView adjustSubviews];
}

- (void)newDoc:(id)sender {
    self.fileURL = nil;
    self.editorView.text =
        @"#import <Foundation/Foundation.h>\n"
         "\n"
         "int main(int argc, const char *argv[]) {\n"
         "    @autoreleasepool {\n"
         "        NSLog(@\"Hello from Lucid!\");\n"
         "    }\n"
         "    return 0;\n"
         "}\n";

    self.window.title = @"Lucid — Untitled.m";
}

- (void)openDoc:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = YES;

    if ([panel runModal] == NSModalResponseOK) {
        [self openURL:panel.URL];
    }
}

- (void)openURL:(NSURL *)url {
    NSURL *cleanURL = url.standardizedURL;
    BOOL isDirectory = NO;

    if ([[NSFileManager defaultManager] fileExistsAtPath:cleanURL.path
                                            isDirectory:&isDirectory] &&
        isDirectory) {
        [self.fileTree loadDirectory:cleanURL];
        self.fileTree.hidden = NO;
        [self.splitView setPosition:220.0 ofDividerAtIndex:0];
        [self.splitView adjustSubviews];
        self.window.title =
            [NSString stringWithFormat:@"Lucid — %@", cleanURL.lastPathComponent];
        return;
    }

    [self openFileAtURL:cleanURL];
}

- (void)openFileAtURL:(NSURL *)url {
    NSError *error = nil;
    NSString *text = [NSString stringWithContentsOfURL:url
                                              encoding:NSUTF8StringEncoding
                                                 error:&error];

    if (!text) {
        NSString *message = error.localizedDescription ?: @"The file could not be opened.";
        [self presentAlertWithTitle:@"Unable to Open File" message:message];
        return;
    }

    self.fileURL = url;
    self.editorView.text = text;
    self.window.title = [NSString stringWithFormat:@"Lucid — %@", url.lastPathComponent];
    [self.editorView focus];
}

- (void)saveDoc:(id)sender {
    if (self.fileURL) {
        NSError *error = nil;
        BOOL saved = [self.editorView.text writeToURL:self.fileURL
                                           atomically:YES
                                             encoding:NSUTF8StringEncoding
                                                error:&error];
        if (!saved) {
            NSString *message = error.localizedDescription ?: @"The file could not be saved.";
            [self presentAlertWithTitle:@"Unable to Save File" message:message];
        }
        return;
    }

    NSSavePanel *panel = [NSSavePanel savePanel];
    if ([panel runModal] != NSModalResponseOK) {
        return;
    }

    NSError *error = nil;
    BOOL saved = [self.editorView.text writeToURL:panel.URL
                                       atomically:YES
                                         encoding:NSUTF8StringEncoding
                                            error:&error];
    if (!saved) {
        NSString *message = error.localizedDescription ?: @"The file could not be saved.";
        [self presentAlertWithTitle:@"Unable to Save File" message:message];
        return;
    }

    self.fileURL = panel.URL;
    self.window.title = [NSString stringWithFormat:@"Lucid — %@", panel.URL.lastPathComponent];
}

- (void)buildAndRun:(id)sender {
    [self saveDoc:nil];
    if (!self.fileURL) {
        return;
    }

    NSURL *targetURL = self.fileURL;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSTask *task = [[NSTask alloc] init];
        task.launchPath = @"/bin/zsh";

        NSString *command = [NSString stringWithFormat:
            @"clang -fobjc-arc -framework Cocoa \"%@\" -o /tmp/lucid_run 2>&1 "
             "&& /tmp/lucid_run 2>&1",
            targetURL.path];
        task.arguments = @[@"-c", command];

        NSPipe *pipe = [NSPipe pipe];
        task.standardOutput = pipe;
        task.standardError = pipe;

        NSError *launchError = nil;
        NSString *output = @"";
        int exitCode = -1;

        if ([task launchAndReturnError:&launchError]) {
            NSData *data = [[pipe fileHandleForReading] readDataToEndOfFile];
            [task waitUntilExit];

            output = [[NSString alloc] initWithData:data
                                           encoding:NSUTF8StringEncoding] ?: @"";
            exitCode = task.terminationStatus;
        } else {
            output = launchError.localizedDescription ?: @"The build process could not be started.";
        }

        NSString *cleanOutput = [[output
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
            stringByReplacingOccurrencesOfString:@"\n"
                                      withString:@" | "];

        dispatch_async(dispatch_get_main_queue(), ^{
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = exitCode == 0 ? @"Build & Run Succeeded" : @"Build & Run Failed";

            if (cleanOutput.length > 0) {
                alert.informativeText = cleanOutput;
            } else if (exitCode == 0) {
                alert.informativeText = @"The program finished successfully.";
            } else {
                alert.informativeText =
                    [NSString stringWithFormat:@"The process exited with code %d.", exitCode];
            }

            [alert beginSheetModalForWindow:self.window completionHandler:nil];
        });
    });
}

- (void)presentAlertWithTitle:(NSString *)title message:(NSString *)message {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText = message;
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
}

#pragma mark - NSSplitViewDelegate

- (CGFloat)splitView:(NSSplitView *)splitView
    constrainMinCoordinate:(CGFloat)proposedMinimumPosition
          ofSubviewAt:(NSInteger)dividerIndex {
    return 150.0;
}

- (CGFloat)splitView:(NSSplitView *)splitView
    constrainMaxCoordinate:(CGFloat)proposedMaximumPosition
          ofSubviewAt:(NSInteger)dividerIndex {
    return 450.0;
}

@end