#import <Cocoa/Cocoa.h>

@interface MainWindow : NSWindowController <NSSplitViewDelegate>

- (void)openURL:(NSURL *)url;
- (void)newDoc:(id)sender;
- (void)openDoc:(id)sender;
- (void)saveDoc:(id)sender;
- (void)toggleSidebar:(id)sender;
- (void)buildAndRun:(id)sender;

@end
