#import "Syntax.h"

@implementation Syntax

+ (void)highlight:(NSTextStorage *)storage {
    NSString *text = storage.string;
    NSRange fullRange = NSMakeRange(0, text.length);
    if (fullRange.length == 0) return;

    // Each capturing group corresponds to one color below.
    static NSRegularExpression *regex;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *pattern =
            @"(//[^\\r\\n]*|/\\*[\\s\\S]*?\\*/)"                         // 1: comments
            @"|(@?\"(?:[^\"\\\\]|\\\\.)*\")"                              // 2: strings
            @"|(^[ \\t]*#[ \\t]*[A-Za-z_][A-Za-z0-9_]*)"                 // 3: directives
            @"|(\\b(?:if|else|for|while|do|switch|case|default|break|"
                "continue|return|sizeof|typedef|enum|self|super|nil|Nil|"
                "YES|NO)\\b)"                                             // 4: keywords
            @"|(\\b(?:NS[A-Z][A-Za-z0-9_]*|CG[A-Z][A-Za-z0-9_]*|BOOL|"
                "id|SEL|IMP|Class|instancetype|void|int|char|short|long|"
                "float|double|unsigned|signed|const|volatile|static|"
                "extern|struct|union)\\b)"                                // 5: types
            @"|(@[A-Za-z_][A-Za-z0-9_]*)"                                // 6: Objective-C tokens
            @"|(\\b(?:0[xX][0-9A-Fa-f]+|[0-9]+(?:\\.[0-9]+)?"
                "(?:[eE][+-]?[0-9]+)?)[fFuUlL]*\\b)";                     // 7: numbers

        NSError *error = nil;
        regex = [[NSRegularExpression alloc]
            initWithPattern:pattern
                    options:NSRegularExpressionAnchorsMatchLines
                      error:&error];

        if (!regex) {
            NSLog(@"Syntax highlighting regex failed to compile: %@", error);
        }
    });

    if (!regex) return;

    NSArray<NSColor *> *colors = @[
        [NSColor colorWithRed:0.45 green:0.49 blue:0.55 alpha:1.0], // comments
        [NSColor colorWithRed:0.59 green:0.76 blue:0.47 alpha:1.0], // strings
        [NSColor colorWithRed:0.88 green:0.62 blue:0.38 alpha:1.0], // directives
        [NSColor colorWithRed:0.78 green:0.47 blue:0.86 alpha:1.0], // keywords
        [NSColor colorWithRed:0.38 green:0.78 blue:0.88 alpha:1.0], // types
        [NSColor colorWithRed:0.92 green:0.44 blue:0.48 alpha:1.0], // Objective-C tokens
        [NSColor colorWithRed:0.88 green:0.72 blue:0.42 alpha:1.0]  // numbers
    ];

    [storage beginEditing];

    NSColor *foreground =
        [NSColor colorWithRed:0.86 green:0.88 blue:0.91 alpha:1.0];
    [storage addAttribute:NSForegroundColorAttributeName
                    value:foreground
                    range:fullRange];

    [regex enumerateMatchesInString:text
                             options:0
                               range:fullRange
                          usingBlock:^(NSTextCheckingResult *match,
                                       NSMatchingFlags flags,
                                       BOOL *stop) {
        for (NSUInteger group = 1; group <= colors.count; group++) {
            NSRange range = [match rangeAtIndex:group];
            if (range.location != NSNotFound) {
                [storage addAttribute:NSForegroundColorAttributeName
                                value:colors[group - 1]
                                range:range];
                break;
            }
        }
    }];

    [storage endEditing];
}

@end