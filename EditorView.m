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

@interface EditorView ()
@property (nonatomic, strong) LucidTextView *textView;
@end

@implementation EditorView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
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

        self.textView.delegate = self;
        self.textView.richText = NO;
        self.textView.usesFindBar = YES;
        self.textView.font = [NSFont monospacedSystemFontOfSize:14.0 weight:NSFontWeightRegular];
        self.textView.backgroundColor = [NSColor colorWithRed:0.11 green:0.12 blue:0.14 alpha:1.0];
        self.textView.textColor = [NSColor colorWithRed:0.86 green:0.88 blue:0.91 alpha:1.0];
        self.textView.insertionPointColor = [NSColor systemCyanColor];
        self.textView.textContainerInset = NSMakeSize(20, 12);

        self.textView.automaticQuoteSubstitutionEnabled = NO;
        self.textView.automaticDashSubstitutionEnabled = NO;
        self.textView.automaticTextReplacementEnabled = NO;
        self.textView.automaticSpellingCorrectionEnabled = NO;
        self.textView.continuousSpellCheckingEnabled = NO;

        scroll.documentView = self.textView;
        [self addSubview:scroll];
    }
    return self;
}

- (NSString *)text {
    return self.textView.string;
}

- (void)setText:(NSString *)text {
    self.textView.string = text ?: @"";
    [Syntax highlight:self.textView.textStorage];
}

- (NSUInteger)lineCount {
    return [[self.textView.string componentsSeparatedByString:@"\n"] count];
}

- (void)focus {
    [self.window makeFirstResponder:self.textView];
}

- (void)textDidChange:(NSNotification *)notification {
    [Syntax highlight:self.textView.textStorage];
    if (self.onTextChange) self.onTextChange();
}

@end
