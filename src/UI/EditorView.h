#import <Cocoa/Cocoa.h>
#include <stdatomic.h>
#include <stdint.h>

@interface EditorView : NSView <NSTextViewDelegate> {
@private
    _Atomic(uint64_t) _documentRevision;
}

@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *fileName;

- (void)setText:(NSString *)text fileName:(NSString *)fileName;
- (void)setLoading:(BOOL)loading;
- (void)focus;

@end
