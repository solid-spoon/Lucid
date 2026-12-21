#import "MainWindow.h"
#import "FileTree.h"
#import "EditorView.h"
#include <signal.h>

static const NSTimeInterval LucidTaskTimeout = 300.0;
static const NSTimeInterval LucidTaskKillGracePeriod = 2.0;

static BOOL LucidLaunchTask(NSTask *task,
                            NSURL *outputURL,
                            BOOL *timedOut,
                            NSError **launchError) {
    NSFileManager *fileManager = [NSFileManager defaultManager];
    if (![fileManager createFileAtPath:outputURL.path
                              contents:[NSData data]
                            attributes:nil]) {
        if (launchError) {
            *launchError = [NSError errorWithDomain:NSCocoaErrorDomain
                                               code:NSFileWriteUnknownError
                                           userInfo:@{NSLocalizedDescriptionKey:
                                               @"Could not create the process output file."}];
        }
        return NO;
    }

    NSFileHandle *outputHandle = [NSFileHandle fileHandleForWritingAtPath:outputURL.path];
    NSFileHandle *nullInput = [NSFileHandle fileHandleForReadingAtPath:@"/dev/null"];
    if (!outputHandle || !nullInput) {
        if (outputHandle) [outputHandle closeFile];
        if (launchError) {
            *launchError = [NSError errorWithDomain:NSCocoaErrorDomain
                                               code:NSFileReadUnknownError
                                           userInfo:@{NSLocalizedDescriptionKey:
                                               @"Could not open process input or output."}];
        }
        return NO;
    }

    task.standardInput = nullInput;
    task.standardOutput = outputHandle;
    task.standardError = outputHandle;

    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        [outputHandle closeFile];
        if (launchError) *launchError = error;
        return NO;
    }

    __block BOOL didTimeout = NO;
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    dispatch_block_t timeoutBlock = dispatch_block_create(0, ^{
        if (!task.isRunning) return;

        @synchronized (task) {
            didTimeout = YES;
        }

        pid_t processID = task.processIdentifier;
        if (processID > 0) kill(processID, SIGTERM);

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(LucidTaskKillGracePeriod * NSEC_PER_SEC)),
                       queue, ^{
            if (task.isRunning) {
                pid_t runningProcessID = task.processIdentifier;
                if (runningProcessID > 0) kill(runningProcessID, SIGKILL);
            }
        });
    });

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(LucidTaskTimeout * NSEC_PER_SEC)),
                   queue, timeoutBlock);
    [task waitUntilExit];
    dispatch_block_cancel(timeoutBlock);
    [outputHandle synchronizeFile];
    [outputHandle closeFile];

    @synchronized (task) {
        if (timedOut) *timedOut = didTimeout;
    }
    return YES;
}

static NSString *LucidReadTaskOutput(NSURL *url) {
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (!data || data.length == 0) return @"";
    NSString *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!output) output = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    return output ?: @"Process output was not valid text.";
}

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
@property (nonatomic, assign) NSUInteger fileOpenGeneration;
@property (nonatomic, assign) BOOL openingFile;
@property (nonatomic, copy) NSString *titleBeforeFileOpen;

- (BOOL)saveDocument;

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

    self.fileTree.onFileMove = ^(NSURL *oldURL, NSURL *newURL) {
        if (!weakSelf.fileURL) return;
        NSString *currentPath = weakSelf.fileURL.path;
        NSString *oldPath = oldURL.path;
        if ([currentPath isEqualToString:oldPath]) {
            weakSelf.fileURL = newURL;
            weakSelf.editorView.fileName = newURL.lastPathComponent;
            weakSelf.window.title = [NSString stringWithFormat:@"Lucid — %@", newURL.lastPathComponent];
        } else if ([currentPath hasPrefix:[oldPath stringByAppendingString:@"/"]]) {
            NSString *rel = [currentPath substringFromIndex:oldPath.length];
            weakSelf.fileURL = [NSURL fileURLWithPath:[newURL.path stringByAppendingString:rel]];
        }
    };

    self.fileTree.onFileDelete = ^(NSURL *deletedURL) {
        if (!weakSelf.fileURL) return;
        NSString *currentPath = weakSelf.fileURL.path;
        NSString *delPath = deletedURL.path;
        if ([currentPath isEqualToString:delPath] || [currentPath hasPrefix:[delPath stringByAppendingString:@"/"]]) {
            weakSelf.fileURL = nil;
            weakSelf.window.title = @"Lucid — Untitled";
        }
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
    self.fileOpenGeneration++;
    self.openingFile = NO;
    self.titleBeforeFileOpen = nil;
    [self.editorView setLoading:NO];
    self.fileURL = nil;
    [self.editorView setText:
        @"#import <Foundation/Foundation.h>\n"
         "\n"
         "int main(int argc, const char *argv[]) {\n"
         "    @autoreleasepool {\n"
         "        NSLog(@\"Hello from Lucid!\");\n"
         "    }\n"
         "    return 0;\n"
         "}\n"
        fileName:@"Untitled.m"];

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
        self.fileOpenGeneration++;
        self.openingFile = NO;
        self.titleBeforeFileOpen = nil;
        [self.editorView setLoading:NO];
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
    NSUInteger generation = ++self.fileOpenGeneration;
    if (!self.openingFile) self.titleBeforeFileOpen = self.window.title;
    self.openingFile = YES;
    [self.editorView setLoading:YES];
    self.window.title = [NSString stringWithFormat:@"Lucid — Opening %@…", url.lastPathComponent];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSString *text = [NSString stringWithContentsOfURL:url
                                                  encoding:NSUTF8StringEncoding
                                                     error:&error];

        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || generation != strongSelf.fileOpenGeneration) return;
            strongSelf.openingFile = NO;
            [strongSelf.editorView setLoading:NO];

            if (!text) {
                strongSelf.window.title = strongSelf.titleBeforeFileOpen ?: @"Lucid — Untitled";
                strongSelf.titleBeforeFileOpen = nil;
                NSString *message = error.localizedDescription ?: @"The file could not be opened.";
                [strongSelf presentAlertWithTitle:@"Unable to Open File" message:message];
                return;
            }

            strongSelf.fileURL = url;
            [strongSelf.editorView setText:text fileName:url.lastPathComponent];
            strongSelf.window.title = [NSString stringWithFormat:@"Lucid — %@", url.lastPathComponent];
            strongSelf.titleBeforeFileOpen = nil;
            [strongSelf.editorView focus];
        });
    });
}

- (void)saveDoc:(id)sender {
    [self saveDocument];
}

- (BOOL)saveDocument {
    if (self.openingFile) return NO;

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
        return saved;
    }

    NSSavePanel *panel = [NSSavePanel savePanel];
    if ([panel runModal] != NSModalResponseOK) {
        return NO;
    }

    NSError *error = nil;
    BOOL saved = [self.editorView.text writeToURL:panel.URL
                                       atomically:YES
                                         encoding:NSUTF8StringEncoding
                                            error:&error];
    if (!saved) {
        NSString *message = error.localizedDescription ?: @"The file could not be saved.";
        [self presentAlertWithTitle:@"Unable to Save File" message:message];
        return NO;
    }

    self.fileURL = panel.URL;
    self.editorView.fileName = panel.URL.lastPathComponent;
    self.window.title = [NSString stringWithFormat:@"Lucid — %@", panel.URL.lastPathComponent];
    return YES;
}

- (void)buildAndRun:(id)sender {
    if (![self saveDocument] || !self.fileURL) {
        return;
    }

    NSURL *targetURL = self.fileURL;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSFileManager *fileManager = [NSFileManager defaultManager];
        NSString *temporaryName = [NSString stringWithFormat:@"Lucid-%@", NSUUID.UUID.UUIDString];
        NSURL *temporaryDirectory = [NSURL fileURLWithPath:
            [NSTemporaryDirectory() stringByAppendingPathComponent:temporaryName]
                                                isDirectory:YES];
        NSError *directoryError = nil;
        NSMutableString *output = [NSMutableString string];
        BOOL succeeded = NO;

        if (![fileManager createDirectoryAtURL:temporaryDirectory
                   withIntermediateDirectories:NO
                                    attributes:nil
                                         error:&directoryError]) {
            [output appendString:directoryError.localizedDescription ?: @"Could not create a temporary build directory."];
        } else {
            @try {
                NSURL *binaryURL = [temporaryDirectory URLByAppendingPathComponent:@"LucidRun"];
                NSURL *compileOutputURL = [temporaryDirectory URLByAppendingPathComponent:@"compile.log"];
                NSTask *compileTask = [[NSTask alloc] init];
                compileTask.executableURL = [NSURL fileURLWithPath:@"/usr/bin/clang"];
                compileTask.arguments = @[@"-fobjc-arc", @"-framework", @"Cocoa",
                                          targetURL.path, @"-o", binaryURL.path];

                BOOL compileTimedOut = NO;
                NSError *launchError = nil;
                if (!LucidLaunchTask(compileTask, compileOutputURL, &compileTimedOut, &launchError)) {
                    [output appendString:launchError.localizedDescription ?: @"The compiler could not be started."];
                } else {
                    [output appendString:LucidReadTaskOutput(compileOutputURL)];
                    if (compileTimedOut) {
                        [output appendFormat:@"\nCompilation exceeded the %.0f second time limit.", LucidTaskTimeout];
                    } else if (compileTask.terminationStatus == 0) {
                        NSURL *runOutputURL = [temporaryDirectory URLByAppendingPathComponent:@"run.log"];
                        NSTask *runTask = [[NSTask alloc] init];
                        runTask.executableURL = binaryURL;
                        runTask.arguments = @[];

                        BOOL runTimedOut = NO;
                        launchError = nil;
                        if (!LucidLaunchTask(runTask, runOutputURL, &runTimedOut, &launchError)) {
                            [output appendString:launchError.localizedDescription ?: @"The program could not be started."];
                        } else {
                            NSString *runOutput = LucidReadTaskOutput(runOutputURL);
                            if (runOutput.length > 0) {
                                if (output.length > 0) [output appendString:@"\n"];
                                [output appendString:runOutput];
                            }
                            if (runTimedOut) {
                                [output appendFormat:@"\nThe program exceeded the %.0f second time limit.", LucidTaskTimeout];
                            } else {
                                succeeded = runTask.terminationStatus == 0;
                                if (!succeeded && runOutput.length == 0) {
                                    [output appendFormat:@"The program exited with code %d.",
                                        runTask.terminationStatus];
                                }
                            }
                        }
                    } else if (output.length == 0) {
                        [output appendFormat:@"Compiler exited with code %d.",
                            compileTask.terminationStatus];
                    }
                }
            } @finally {
                NSError *cleanupError = nil;
                if (![fileManager removeItemAtURL:temporaryDirectory error:&cleanupError]) {
                    NSLog(@"Lucid: could not remove temporary build directory %@: %@",
                          temporaryDirectory.path, cleanupError.localizedDescription);
                }
            }
        }

        NSString *cleanOutput = [[output
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
            stringByReplacingOccurrencesOfString:@"\n"
                                      withString:@" | "];

        dispatch_async(dispatch_get_main_queue(), ^{
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = succeeded ? @"Build & Run Succeeded" : @"Build & Run Failed";

            if (cleanOutput.length > 0) {
                alert.informativeText = cleanOutput;
            } else if (succeeded) {
                alert.informativeText = @"The program finished successfully.";
            } else {
                alert.informativeText = @"The process exited without output.";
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
