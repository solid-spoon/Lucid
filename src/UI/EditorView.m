#import "EditorView.h"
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

@interface EditorView () <NSTextStorageDelegate>
@property (nonatomic, strong) LucidTextView *textView;
@property (nonatomic, assign) BOOL assigningTextProgrammatically;
@property (nonatomic, assign) NSRange pendingEditedRange;
@property (nonatomic, assign) NSInteger pendingChangeInLength;
- (NSRange)visibleRangeForText:(NSString *)text;
- (void)applyHighlightBatch:(nullable LucidHighlightBatch *)batch
                      error:(nullable NSError *)error
                   revision:(uint64_t)revision;
@end

@implementation EditorView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        atomic_init(&_documentRevision, 0);
        self.pendingEditedRange = NSMakeRange(NSNotFound, 0);
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:self.bounds];
        scroll.hasVerticalScroller = YES;
        scroll.hasHorizontalScroller = YES;
        scroll.scrollerStyle = NSScrollerStyleOverlay;
        scroll.autohidesScrollers = YES;
        scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        scroll.drawsBackground = NO;

        self.textView = [[LucidTextView alloc] initWithFrame:scroll.bounds];
        self.textView.minSize = NSMakeSize(0.0, scroll.contentSize.height);
        self.textView.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
        self.textView.verticallyResizable = YES;
        self.textView.horizontallyResizable = YES;
        self.textView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        self.textView.textContainer.containerSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
        self.textView.textContainer.widthTracksTextView = NO;
        self.textView.layoutManager.allowsNonContiguousLayout = YES;

        self.textView.delegate = self;
        self.textView.textStorage.delegate = self;
        self.textView.richText = NO;
        self.textView.usesFindBar = YES;
        self.textView.font = [NSFont monospacedSystemFontOfSize:14.0 weight:NSFontWeightRegular];
        self.textView.backgroundColor = [Syntax backgroundColor];
        self.textView.textColor = [Syntax defaultColor];
        self.textView.insertionPointColor =
            [NSColor colorWithSRGBRed:0.0 green:0.75 blue:0.95 alpha:1.0];
        self.textView.textContainerInset = NSMakeSize(20, 12);

        self.textView.automaticQuoteSubstitutionEnabled = NO;
        self.textView.automaticDashSubstitutionEnabled = NO;
        self.textView.automaticTextReplacementEnabled = NO;
        self.textView.automaticSpellingCorrectionEnabled = NO;
        self.textView.continuousSpellCheckingEnabled = NO;
        self.textView.grammarCheckingEnabled = NO;

        scroll.documentView = self.textView;
        [self addSubview:scroll];
    }
    return self;
}

- (NSString *)text {
    return self.textView.string;
}

- (void)setText:(NSString *)text {
    [self setText:text fileName:self.fileName];
}

- (void)setText:(NSString *)text fileName:(NSString *)fileName {
    _fileName = [fileName copy];
    uint64_t revision = atomic_fetch_add_explicit(&_documentRevision, 1, memory_order_seq_cst) + 1;
    self.assigningTextProgrammatically = YES;
    @try {
        self.textView.string = text ?: @"";
    } @finally {
        self.assigningTextProgrammatically = NO;
    }
    self.pendingEditedRange = NSMakeRange(NSNotFound, 0);
    self.pendingChangeInLength = 0;
    NSUInteger length = self.textView.textStorage.length;
    if (length > 0) {
        [self.textView.layoutManager removeTemporaryAttribute:NSForegroundColorAttributeName
                                           forCharacterRange:NSMakeRange(0, length)];
    }
    [self scheduleHighlightForText:self.textView.string
                          fileName:self.fileName
                       editedRange:NSMakeRange(NSNotFound, 0)
                    changeInLength:0
                          revision:revision
                      visibleRange:[self visibleRangeForText:self.textView.string]];
}

- (void)setFileName:(NSString *)fileName {
    _fileName = [fileName copy];
    uint64_t revision = atomic_fetch_add_explicit(&_documentRevision, 1, memory_order_seq_cst) + 1;
    NSUInteger length = self.textView.textStorage.length;
    if (length > 0) {
        [self.textView.layoutManager removeTemporaryAttribute:NSForegroundColorAttributeName
                                           forCharacterRange:NSMakeRange(0, length)];
    }
    [self scheduleHighlightForText:self.textView.string
                          fileName:_fileName
                       editedRange:NSMakeRange(NSNotFound, 0)
                    changeInLength:0
                          revision:revision
                      visibleRange:[self visibleRangeForText:self.textView.string]];
}

- (void)focus {
    [self.window makeFirstResponder:self.textView];
}

- (void)setLoading:(BOOL)loading {
    self.textView.editable = !loading;
}

- (void)textDidChange:(NSNotification *)notification {
    if (self.assigningTextProgrammatically) return;
    NSTextStorage *storage = self.textView.textStorage;
    NSRange editedRange = self.pendingEditedRange.location != NSNotFound
        ? self.pendingEditedRange : storage.editedRange;
    NSInteger changeInLength = self.pendingEditedRange.location != NSNotFound
        ? self.pendingChangeInLength : storage.changeInLength;
    self.pendingEditedRange = NSMakeRange(NSNotFound, 0);
    self.pendingChangeInLength = 0;
    uint64_t revision = atomic_fetch_add_explicit(&_documentRevision, 1, memory_order_seq_cst) + 1;

    NSUInteger length = storage.length;
    if (length > 0) {
        NSUInteger location = MIN(editedRange.location, length - 1);
        NSRange changedLine = [storage.string lineRangeForRange:NSMakeRange(location, 0)];
        [self.textView.layoutManager removeTemporaryAttribute:NSForegroundColorAttributeName
                                           forCharacterRange:changedLine];
    }

    [self scheduleHighlightForText:storage.string
                          fileName:self.fileName
                       editedRange:editedRange
                    changeInLength:changeInLength
                          revision:revision
                      visibleRange:NSMakeRange(0, 0)];
}

- (void)textStorage:(NSTextStorage *)textStorage
    didProcessEditing:(NSTextStorageEditActions)editedMask
                range:(NSRange)editedRange
      changeInLength:(NSInteger)delta {
    if (self.assigningTextProgrammatically ||
        (editedMask & NSTextStorageEditedCharacters) == 0) {
        return;
    }
    self.pendingEditedRange = editedRange;
    self.pendingChangeInLength = delta;
}

- (NSRange)visibleRangeForText:(NSString *)text {
    if (text.length == 0) return NSMakeRange(0, 0);

    NSLayoutManager *layoutManager = self.textView.layoutManager;
    NSRect visibleRect = self.textView.visibleRect;
    visibleRect.origin.x -= self.textView.textContainerInset.width;
    visibleRect.origin.y -= self.textView.textContainerInset.height;
    NSRange glyphRange = [layoutManager glyphRangeForBoundingRect:visibleRect
                                                   inTextContainer:self.textView.textContainer];
    NSRange visibleRange = [layoutManager characterRangeForGlyphRange:glyphRange
                                                      actualGlyphRange:NULL];
    if (visibleRange.location == NSNotFound || visibleRange.length == 0) {
        visibleRange = self.textView.selectedRange;
        if (visibleRange.location == NSNotFound || visibleRange.location >= text.length) {
            visibleRange = NSMakeRange(0, MIN(text.length, 1));
        }
    }

    visibleRange.location = MIN(visibleRange.location, text.length - 1);
    if (visibleRange.length > text.length - visibleRange.location) {
        visibleRange.length = text.length - visibleRange.location;
    }

    NSUInteger start = visibleRange.location;
    NSUInteger end = NSMaxRange(visibleRange);
    for (NSUInteger line = 0; line < 50 && start > 0; line++) {
        start = [text lineRangeForRange:NSMakeRange(start - 1, 0)].location;
    }
    for (NSUInteger line = 0; line < 50 && end < text.length; line++) {
        end = NSMaxRange([text lineRangeForRange:NSMakeRange(end, 0)]);
    }
    return NSMakeRange(start, end - start);
}

- (void)scheduleHighlightForText:(NSString *)text
                         fileName:(NSString *)fileName
                      editedRange:(NSRange)editedRange
                   changeInLength:(NSInteger)changeInLength
                         revision:(uint64_t)revision
                     visibleRange:(NSRange)visibleRange {
    NSString *source = [text copy] ?: @"";
    NSString *name = [fileName copy];
    static dispatch_queue_t highlightQueue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        highlightQueue = dispatch_queue_create("com.solidspoon.Lucid.syntax-highlighting",
                                               DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(highlightQueue,
                                  dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
    });

    dispatch_async(highlightQueue, ^{
        if (atomic_load_explicit(&self->_documentRevision, memory_order_seq_cst) != revision) return;

        static LucidIncrementalHighlighter *incrementalHighlighter;
        static NSString *incrementalFileName;

        if (!incrementalHighlighter ||
            !((incrementalFileName == name) || [incrementalFileName isEqualToString:name])) {
            incrementalHighlighter = [Syntax incrementalHighlighterForFileName:name];
            incrementalFileName = [name copy];
        }

        if (incrementalHighlighter && visibleRange.length > 0 &&
            editedRange.location == NSNotFound) {
            NSError *visibleError = nil;
            LucidHighlightBatch *visibleBatch =
                [incrementalHighlighter highlightVisibleText:source
                                                visibleRange:visibleRange
                                               shouldCancel:^BOOL{
                    return atomic_load_explicit(&self->_documentRevision,
                                                memory_order_seq_cst) != revision;
                }
                                                        error:&visibleError];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self applyHighlightBatch:visibleBatch error:visibleError revision:revision];
            });
        }

        NSError *error = nil;
        LucidHighlightBatch *batch = incrementalHighlighter
            ? [incrementalHighlighter updateText:source
                                     editedRange:editedRange
                                  changeInLength:changeInLength
                                    shouldCancel:^BOOL{
                return atomic_load_explicit(&self->_documentRevision,
                                            memory_order_seq_cst) != revision;
            }
                                           error:&error]
            : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self applyHighlightBatch:batch error:error revision:revision];
        });
    });
}

- (void)applyHighlightBatch:(LucidHighlightBatch *)batch
                      error:(NSError *)error
                   revision:(uint64_t)revision {
    if (atomic_load_explicit(&_documentRevision, memory_order_seq_cst) != revision) return;

    if (error) NSLog(@"Lucid: syntax highlighting failed: %@", error.localizedDescription);
    NSUInteger length = self.textView.textStorage.length;
    if (length == 0) return;

    NSRange range = batch ? batch.changedRange : NSMakeRange(0, length);
    if (range.location > length) return;
    if (range.length > length - range.location) range.length = length - range.location;
    if (range.length == 0) return;

    NSLayoutManager *layoutManager = self.textView.layoutManager;
    [layoutManager removeTemporaryAttribute:NSForegroundColorAttributeName
                          forCharacterRange:range];
    if (!batch || batch.spanData.length == 0) return;

    NSMutableDictionary<NSString *, NSDictionary<NSAttributedStringKey, id> *> *attributesByScope =
        [NSMutableDictionary dictionary];
    NSUInteger count = batch.spanData.length / sizeof(LucidHighlightSpan);
    const LucidHighlightSpan *spans = batch.spanData.bytes;
    for (NSUInteger index = 0; index < count; index++) {
        LucidHighlightSpan span = spans[index];
        if (span.scope >= batch.scopes.count || span.range.location >= length) continue;
        if (span.range.length > length - span.range.location) {
            span.range.length = length - span.range.location;
        }
        if (span.range.length == 0) continue;

        NSString *scope = batch.scopes[span.scope];
        NSDictionary<NSAttributedStringKey, id> *attributes = attributesByScope[scope];
        if (!attributes) {
            NSColor *color = [Syntax colorForScope:scope];
            if (!color) continue;
            attributes = @{NSForegroundColorAttributeName: color};
            attributesByScope[scope] = attributes;
        }
        [layoutManager addTemporaryAttributes:attributes forCharacterRange:span.range];
    }
}

@end
