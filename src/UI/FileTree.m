#import "FileTree.h"

@interface FileNode : NSObject
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) BOOL isDirectory;
@property (nonatomic, strong) NSArray<FileNode *> *children;
@property (nonatomic, assign) BOOL loaded;
@end

@implementation FileNode

- (instancetype)initWithURL:(NSURL *)url isDirectory:(BOOL)isDir {
    self = [super init];
    if (self) {
        _url = url;
        _name = url.lastPathComponent;
        _isDirectory = isDir;
    }
    return self;
}

- (void)loadChildren {
    if (!self.isDirectory || self.loaded) return;
    self.loaded = YES;

    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSURLResourceKey> *keys = @[NSURLIsDirectoryKey];
    NSArray<NSURL *> *contents = [fm contentsOfDirectoryAtURL:self.url
                                    includingPropertiesForKeys:keys
                                                       options:0
                                                         error:nil];
    if (!contents) {
        self.children = @[];
        return;
    }

    NSMutableArray<FileNode *> *nodes = [NSMutableArray array];
    for (NSURL *itemURL in contents) {
        NSString *name = itemURL.lastPathComponent;
        if ([name isEqualToString:@".git"] || [name isEqualToString:@".DS_Store"]) {
            continue;
        }
        NSNumber *isDir = nil;
        [itemURL getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
        [nodes addObject:[[FileNode alloc] initWithURL:itemURL isDirectory:isDir.boolValue]];
    }

    [nodes sortUsingComparator:^NSComparisonResult(FileNode *a, FileNode *b) {
        if (a.isDirectory != b.isDirectory) {
            return a.isDirectory ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a.name localizedStandardCompare:b.name];
    }];

    self.children = nodes;
}

@end

@interface LucidOutlineView : NSOutlineView
@property (nonatomic, copy) void (^onDeleteKey)(void);
@end

@implementation LucidOutlineView

- (void)keyDown:(NSEvent *)event {
    BOOL hasCmd = (event.modifierFlags & NSEventModifierFlagCommand) != 0;
    if (hasCmd && event.keyCode == 51 && self.onDeleteKey) {
        self.onDeleteKey();
        return;
    }
    [super keyDown:event];
}

@end

@interface FileTree ()
@property (nonatomic, strong, readwrite) NSURL *rootURL;
@property (nonatomic, strong) FileNode *rootNode;
@property (nonatomic, strong) NSTextField *headerLabel;
@property (nonatomic, strong) LucidOutlineView *outlineView;
@property (nonatomic, strong) FileNode *contextNode;
@end

@implementation FileTree

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layer.backgroundColor = [NSColor colorWithRed:0.09 green:0.10 blue:0.12 alpha:1.0].CGColor;

        CGFloat headerH = 26.0;
        CGFloat sidePad = 14.0;

        self.headerLabel = [NSTextField labelWithString:@"FOLDER"];
        self.headerLabel.frame = NSMakeRect(sidePad, frame.size.height - headerH, frame.size.width - sidePad * 2.0, 18.0);
        self.headerLabel.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
        self.headerLabel.font = [NSFont monospacedSystemFontOfSize:11.0 weight:NSFontWeightSemibold];
        self.headerLabel.textColor = [NSColor secondaryLabelColor];
        [self addSubview:self.headerLabel];

        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height - headerH - 4.0)];
        scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        scroll.hasVerticalScroller = YES;
        scroll.scrollerStyle = NSScrollerStyleOverlay;
        scroll.autohidesScrollers = YES;
        scroll.drawsBackground = NO;
        scroll.automaticallyAdjustsContentInsets = NO;
        scroll.contentInsets = NSEdgeInsetsMake(0.0, 6.0, 8.0, 6.0);

        self.outlineView = [[LucidOutlineView alloc] initWithFrame:scroll.bounds];
        self.outlineView.dataSource = self;
        self.outlineView.delegate = self;
        self.outlineView.headerView = nil;
        self.outlineView.backgroundColor = [NSColor clearColor];
        self.outlineView.rowHeight = 24.0;
        self.outlineView.indentationPerLevel = 14.0;
        self.outlineView.intercellSpacing = NSMakeSize(0, 2.0);
        self.outlineView.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
        self.outlineView.target = self;
        self.outlineView.doubleAction = @selector(handleDoubleClick:);

        [self.outlineView registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
        self.outlineView.draggingDestinationFeedbackStyle = NSTableViewDraggingDestinationFeedbackStyleRegular;

        __weak typeof(self) weakSelf = self;
        self.outlineView.onDeleteKey = ^{
            NSInteger row = weakSelf.outlineView.selectedRow;
            if (row >= 0) {
                weakSelf.contextNode = [weakSelf.outlineView itemAtRow:row];
                [weakSelf deleteContextItem:nil];
            }
        };

        NSMenu *menu = [[NSMenu alloc] init];
        menu.delegate = self;
        self.outlineView.menu = menu;

        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"FileColumn"];
        col.width = MAX(140.0, frame.size.width - 12.0);
        col.minWidth = 80.0;
        col.resizingMask = NSTableColumnAutoresizingMask;
        [self.outlineView addTableColumn:col];
        self.outlineView.outlineTableColumn = col;

        scroll.documentView = self.outlineView;
        [self addSubview:scroll];
    }
    return self;
}

- (void)loadDirectory:(NSURL *)url {
    self.rootURL = url.standardizedURL;
    self.headerLabel.stringValue = self.rootURL.lastPathComponent.uppercaseString;
    [self refresh];
}

- (void)refresh {
    if (!self.rootURL) return;

    NSMutableSet<NSString *> *expandedPaths = [NSMutableSet set];
    [self collectExpandedPathsFromNode:self.rootNode intoSet:expandedPaths];

    self.rootNode = [[FileNode alloc] initWithURL:self.rootURL isDirectory:YES];
    [self.rootNode loadChildren];
    [self.outlineView reloadData];
    [self restoreExpandedPaths:expandedPaths forNode:self.rootNode];
    [self.outlineView sizeLastColumnToFit];
}

- (void)collectExpandedPathsFromNode:(FileNode *)node intoSet:(NSMutableSet<NSString *> *)set {
    if (!node || !node.loaded) return;
    for (FileNode *child in node.children) {
        if (child.isDirectory && [self.outlineView isItemExpanded:child]) {
            [set addObject:child.url.path];
            [self collectExpandedPathsFromNode:child intoSet:set];
        }
    }
}

- (void)restoreExpandedPaths:(NSSet<NSString *> *)set forNode:(FileNode *)node {
    if (!node || set.count == 0) return;
    for (FileNode *child in node.children) {
        if (child.isDirectory && [set containsObject:child.url.path]) {
            [self.outlineView expandItem:child];
            [self restoreExpandedPaths:set forNode:child];
        }
    }
}

- (void)handleDoubleClick:(id)sender {
    NSInteger row = self.outlineView.clickedRow;
    if (row < 0) return;

    FileNode *node = [self.outlineView itemAtRow:row];
    if (node.isDirectory) {
        if ([self.outlineView isItemExpanded:node]) {
            [self.outlineView collapseItem:node];
        } else {
            [self.outlineView expandItem:node];
        }
    }
}

#pragma mark - Drag & Drop

- (id<NSPasteboardWriting>)outlineView:(NSOutlineView *)outlineView pasteboardWriterForItem:(id)item {
    FileNode *node = item;
    return node.url;
}

- (NSDragOperation)outlineView:(NSOutlineView *)outlineView
                  validateDrop:(id<NSDraggingInfo>)info
                  proposedItem:(id)item
            proposedChildIndex:(NSInteger)index {
    (void)index;
    FileNode *targetNode = item;
    if (targetNode && !targetNode.isDirectory) {
        targetNode = [outlineView parentForItem:targetNode];
    }
    [outlineView setDropItem:targetNode dropChildIndex:NSOutlineViewDropOnItemIndex];

    NSURL *destDir = targetNode ? targetNode.url : self.rootURL;
    BOOL isDirectory = NO;
    if (!destDir || ![[NSFileManager defaultManager] fileExistsAtPath:destDir.path
                                                          isDirectory:&isDirectory] ||
        !isDirectory) {
        return NSDragOperationNone;
    }

    NSArray<NSURL *> *urls = [info.draggingPasteboard readObjectsForClasses:@[[NSURL class]]
                                                                    options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (urls.count == 0) return NSDragOperationNone;

    for (NSURL *srcURL in urls) {
        NSURL *cleanSrc = srcURL.standardizedURL;
        if ([cleanSrc.URLByDeletingLastPathComponent.path isEqualToString:destDir.path]) {
            return NSDragOperationNone;
        }
        if ([destDir.path isEqualToString:cleanSrc.path] ||
            [destDir.path hasPrefix:[cleanSrc.path stringByAppendingString:@"/"]]) {
            return NSDragOperationNone;
        }
    }
    return NSDragOperationMove;
}

- (BOOL)outlineView:(NSOutlineView *)outlineView
         acceptDrop:(id<NSDraggingInfo>)info
               item:(id)item
         childIndex:(NSInteger)index {
    (void)index;
    FileNode *targetNode = item;
    if (targetNode && !targetNode.isDirectory) {
        targetNode = [outlineView parentForItem:targetNode];
    }
    NSURL *destDir = targetNode ? targetNode.url : self.rootURL;
    BOOL isDirectory = NO;
    if (!destDir || ![[NSFileManager defaultManager] fileExistsAtPath:destDir.path
                                                          isDirectory:&isDirectory] ||
        !isDirectory) {
        return NO;
    }

    NSArray<NSURL *> *urls = [info.draggingPasteboard readObjectsForClasses:@[[NSURL class]]
                                                                    options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (urls.count == 0) return NO;

    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL movedAny = NO;

    for (NSURL *srcURL in urls) {
        NSURL *cleanSrc = srcURL.standardizedURL;
        NSURL *destURL = [destDir URLByAppendingPathComponent:cleanSrc.lastPathComponent];
        NSError *error = nil;
        if ([fm moveItemAtURL:cleanSrc toURL:destURL error:&error]) {
            movedAny = YES;
            if (self.onFileMove) self.onFileMove(cleanSrc, destURL);
        } else {
            [self showError:error.localizedDescription ?: @"Failed to move item."];
        }
    }

    if (movedAny) {
        if (targetNode) [outlineView expandItem:targetNode];
        [self refresh];
    }
    return movedAny;
}

#pragma mark - Context Menu

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    if (!self.rootURL) return;

    NSInteger row = self.outlineView.clickedRow;
    self.contextNode = (row >= 0) ? [self.outlineView itemAtRow:row] : nil;

    [menu addItemWithTitle:@"New File…" action:@selector(createNewFile:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"New Folder…" action:@selector(createNewFolder:) keyEquivalent:@""].target = self;

    if (self.contextNode) {
        [menu addItem:[NSMenuItem separatorItem]];
        [menu addItemWithTitle:@"Rename…" action:@selector(renameContextItem:) keyEquivalent:@""].target = self;
        [menu addItemWithTitle:@"Duplicate" action:@selector(duplicateContextItem:) keyEquivalent:@""].target = self;
        [menu addItemWithTitle:@"Move to Trash" action:@selector(deleteContextItem:) keyEquivalent:@""].target = self;
    }

    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItemWithTitle:@"Reveal in Finder" action:@selector(revealInFinder:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Copy Path" action:@selector(copyPath:) keyEquivalent:@""].target = self;
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItemWithTitle:@"Refresh" action:@selector(refresh) keyEquivalent:@""].target = self;
}

#pragma mark - File Operations

- (NSURL *)targetDirectoryForContext {
    if (!self.contextNode) return self.rootURL;
    return self.contextNode.isDirectory
        ? self.contextNode.url
        : self.contextNode.url.URLByDeletingLastPathComponent;
}

- (void)createNewFile:(id)sender {
    NSString *name = [self promptForNameWithTitle:@"New File"
                                          message:@"Enter a name for the new file:"
                                     defaultValue:@""
                                   selectBaseOnly:NO];
    if (name.length == 0) return;

    NSURL *dir = [self targetDirectoryForContext];
    NSURL *newURL = [dir URLByAppendingPathComponent:name];
    NSFileManager *fm = [NSFileManager defaultManager];

    if ([fm fileExistsAtPath:newURL.path]) {
        [self showError:@"A file or folder with this name already exists."];
        return;
    }

    if ([fm createFileAtPath:newURL.path contents:[NSData data] attributes:nil]) {
        if (self.contextNode.isDirectory) [self.outlineView expandItem:self.contextNode];
        [self refresh];
        if (self.onFileSelect) self.onFileSelect(newURL);
    } else {
        [self showError:@"Could not create file."];
    }
}

- (void)createNewFolder:(id)sender {
    NSString *name = [self promptForNameWithTitle:@"New Folder"
                                          message:@"Enter a name for the new folder:"
                                     defaultValue:@""
                                   selectBaseOnly:NO];
    if (name.length == 0) return;

    NSURL *dir = [self targetDirectoryForContext];
    NSURL *newURL = [dir URLByAppendingPathComponent:name];
    NSError *error = nil;

    if ([[NSFileManager defaultManager] createDirectoryAtURL:newURL
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:&error]) {
        if (self.contextNode.isDirectory) [self.outlineView expandItem:self.contextNode];
        [self refresh];
    } else {
        [self showError:error.localizedDescription ?: @"Could not create folder."];
    }
}

- (void)renameContextItem:(id)sender {
    if (!self.contextNode) return;

    NSURL *oldURL = self.contextNode.url;
    NSString *newName = [self promptForNameWithTitle:@"Rename"
                                             message:[NSString stringWithFormat:@"Rename \"%@\" to:", oldURL.lastPathComponent]
                                        defaultValue:oldURL.lastPathComponent
                                      selectBaseOnly:!self.contextNode.isDirectory];
    if (newName.length == 0 || [newName isEqualToString:oldURL.lastPathComponent]) return;

    NSURL *newURL = [oldURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:newName];
    NSError *error = nil;

    if ([[NSFileManager defaultManager] moveItemAtURL:oldURL toURL:newURL error:&error]) {
        [self refresh];
        if (self.onFileMove) self.onFileMove(oldURL, newURL);
    } else {
        [self showError:error.localizedDescription ?: @"Could not rename item."];
    }
}

- (void)duplicateContextItem:(id)sender {
    if (!self.contextNode) return;

    NSURL *srcURL = self.contextNode.url;
    NSURL *dir = srcURL.URLByDeletingLastPathComponent;
    NSString *ext = srcURL.pathExtension;
    NSString *base = ext.length > 0 ? srcURL.lastPathComponent.stringByDeletingPathExtension : srcURL.lastPathComponent;

    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *copyURL = nil;
    for (NSInteger i = 1; i < 1000; i++) {
        NSString *suffix = (i == 1) ? @" copy" : [NSString stringWithFormat:@" copy %ld", (long)i];
        NSString *candidate = ext.length > 0
            ? [NSString stringWithFormat:@"%@%@.%@", base, suffix, ext]
            : [NSString stringWithFormat:@"%@%@", base, suffix];
        NSURL *testURL = [dir URLByAppendingPathComponent:candidate];
        if (![fm fileExistsAtPath:testURL.path]) {
            copyURL = testURL;
            break;
        }
    }

    if (!copyURL) return;
    NSError *error = nil;
    if ([fm copyItemAtURL:srcURL toURL:copyURL error:&error]) {
        [self refresh];
    } else {
        [self showError:error.localizedDescription ?: @"Could not duplicate item."];
    }
}

- (void)deleteContextItem:(id)sender {
    if (!self.contextNode) return;

    NSURL *targetURL = self.contextNode.url;
    NSAlert *confirm = [[NSAlert alloc] init];
    confirm.alertStyle = NSAlertStyleWarning;
    confirm.messageText = [NSString stringWithFormat:@"Move \"%@\" to Trash?", targetURL.lastPathComponent];
    confirm.informativeText = @"You can restore this item from the Trash later.";
    [confirm addButtonWithTitle:@"Move to Trash"];
    [confirm addButtonWithTitle:@"Cancel"];

    if ([confirm runModal] != NSAlertFirstButtonReturn) return;

    NSError *error = nil;
    if ([[NSFileManager defaultManager] trashItemAtURL:targetURL resultingItemURL:nil error:&error]) {
        [self refresh];
        if (self.onFileDelete) self.onFileDelete(targetURL);
    } else {
        [self showError:error.localizedDescription ?: @"Could not move item to Trash."];
    }
}

- (void)revealInFinder:(id)sender {
    NSURL *target = self.contextNode ? self.contextNode.url : self.rootURL;
    if (target) {
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[target]];
    }
}

- (void)copyPath:(id)sender {
    NSURL *target = self.contextNode ? self.contextNode.url : self.rootURL;
    if (target) {
        NSPasteboard *pb = [NSPasteboard generalPasteboard];
        [pb clearContents];
        [pb setString:target.path forType:NSPasteboardTypeString];
    }
}

- (NSString *)promptForNameWithTitle:(NSString *)title
                             message:(NSString *)message
                        defaultValue:(NSString *)defaultValue
                      selectBaseOnly:(BOOL)selectBaseOnly {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText = message;
    [alert addButtonWithTitle:@"OK"];
    [alert addButtonWithTitle:@"Cancel"];

    NSTextField *input = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
    input.stringValue = defaultValue ?: @"";
    alert.accessoryView = input;
    alert.window.initialFirstResponder = input;

    if (selectBaseOnly && defaultValue.length > 0) {
        NSString *base = defaultValue.stringByDeletingPathExtension;
        if (base.length > 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [input.currentEditor setSelectedRange:NSMakeRange(0, base.length)];
            });
        }
    }

    if ([alert runModal] != NSAlertFirstButtonReturn) return nil;

    NSString *trimmed = [input.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmed containsString:@"/"]) {
        [self showError:@"Name cannot contain '/'."];
        return nil;
    }
    return trimmed;
}

- (void)showError:(NSString *)message {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleCritical;
    alert.messageText = @"File Operation Failed";
    alert.informativeText = message;
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
}

#pragma mark - NSOutlineViewDataSource

- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item {
    FileNode *node = item ?: self.rootNode;
    if (!node) return 0;
    [node loadChildren];
    return node.children.count;
}

- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item {
    FileNode *node = item ?: self.rootNode;
    return node.children[index];
}

- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item {
    FileNode *node = item;
    return node.isDirectory;
}

#pragma mark - NSOutlineViewDelegate

- (NSView *)outlineView:(NSOutlineView *)outlineView viewForTableColumn:(NSTableColumn *)tableColumn item:(id)item {
    FileNode *node = item;
    NSTableCellView *cell = [outlineView makeViewWithIdentifier:@"FileCell" owner:self];

    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, tableColumn.width, 24)];
        cell.identifier = @"FileCell";
        cell.autoresizingMask = NSViewWidthSizable;

        NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(4, 4, 15, 15)];
        icon.imageScaling = NSImageScaleProportionallyDown;
        [cell addSubview:icon];
        cell.imageView = icon;

        NSTextField *label = [NSTextField labelWithString:@""];
        label.frame = NSMakeRect(24, 3, MAX(60.0, tableColumn.width - 28.0), 18);
        label.autoresizingMask = NSViewWidthSizable;
        label.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        [cell addSubview:label];
        cell.textField = label;
    }

    cell.textField.stringValue = node.name;
    if (node.isDirectory) {
        cell.imageView.image = [NSImage imageWithSystemSymbolName:@"folder.fill" accessibilityDescription:nil];
        cell.imageView.contentTintColor =
            [NSColor colorWithSRGBRed:0.0 green:0.75 blue:0.95 alpha:1.0];
        cell.textField.textColor = [NSColor colorWithRed:0.86 green:0.88 blue:0.91 alpha:1.0];
    } else {
        cell.imageView.image = [NSImage imageWithSystemSymbolName:@"doc.text" accessibilityDescription:nil];
        cell.imageView.contentTintColor = [NSColor secondaryLabelColor];
        cell.textField.textColor = [NSColor colorWithRed:0.76 green:0.79 blue:0.83 alpha:1.0];
    }

    return cell;
}

- (void)outlineViewSelectionDidChange:(NSNotification *)notification {
    NSInteger row = self.outlineView.selectedRow;
    if (row < 0) return;

    FileNode *node = [self.outlineView itemAtRow:row];
    if (!node.isDirectory && self.onFileSelect) {
		self.onFileSelect(node.url);
	}
}

@end
