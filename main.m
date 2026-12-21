#import <Cocoa/Cocoa.h>
#import "MainWindow.h"

@interface LucidApp : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) MainWindow *mainWindow;
@end

@implementation LucidApp

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.mainWindow = [[MainWindow alloc] init];
    [self buildMenu];

    NSArray<NSString *> *args = [[NSProcessInfo processInfo] arguments];
    if (args.count > 1) {
        [self.mainWindow openURL:[NSURL fileURLWithPath:args[1]]];
    }

    [self.mainWindow showWindow:nil];
    [NSApp activate];
}

- (BOOL)application:(NSApplication *)sender openFile:(NSString *)filename {
    [self.mainWindow openURL:[NSURL fileURLWithPath:filename]];
    return YES;
}

- (void)buildMenu {
    NSMenu *mainMenu = [[NSMenu alloc] init];

    NSMenuItem *fileItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:fileItem];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
    [[fileMenu addItemWithTitle:@"New" action:@selector(newDoc:) keyEquivalent:@"n"] setTarget:self.mainWindow];
    [[fileMenu addItemWithTitle:@"Open…" action:@selector(openDoc:) keyEquivalent:@"o"] setTarget:self.mainWindow];
    [[fileMenu addItemWithTitle:@"Save" action:@selector(saveDoc:) keyEquivalent:@"s"] setTarget:self.mainWindow];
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

    NSMenuItem *viewItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:viewItem];
    NSMenu *viewMenu = [[NSMenu alloc] initWithTitle:@"View"];
    [[viewMenu addItemWithTitle:@"Toggle Sidebar" action:@selector(toggleSidebar:) keyEquivalent:@"b"] setTarget:self.mainWindow];
    [viewItem setSubmenu:viewMenu];

    NSMenuItem *runItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:runItem];
    NSMenu *runMenu = [[NSMenu alloc] initWithTitle:@"Run"];
    [[runMenu addItemWithTitle:@"Build & Run (Obj-C)" action:@selector(buildAndRun:) keyEquivalent:@"r"] setTarget:self.mainWindow];
    [runItem setSubmenu:runMenu];

    [NSApp setMainMenu:mainMenu];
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
