#import <Cocoa/Cocoa.h>

@interface EditorView : NSView <NSTextViewDelegate>

@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) void (^onTextChange)(void);
@property (nonatomic, readonly) NSUInteger lineCount;

- (void)focus;

@end
