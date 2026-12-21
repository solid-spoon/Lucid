#import <Cocoa/Cocoa.h>

@interface EditorView : NSView <NSTextViewDelegate>

@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *fileName;

- (void)focus;

@end
