#import <Cocoa/Cocoa.h>

@interface FileTree : NSView <NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate>

@property (nonatomic, copy) void (^onFileSelect)(NSURL *fileURL);
@property (nonatomic, copy) void (^onFileMove)(NSURL *oldURL, NSURL *newURL);
@property (nonatomic, copy) void (^onFileDelete)(NSURL *deletedURL);
@property (nonatomic, strong, readonly) NSURL *rootURL;

- (void)loadDirectory:(NSURL *)url;
- (void)refresh;

@end
