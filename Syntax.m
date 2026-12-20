#import "Syntax.h"

@implementation Syntax

+ (void)highlight:(NSTextStorage *)storage {
    NSString *text = storage.string;
    NSRange fullRange = NSMakeRange(0, text.length);
    if (fullRange.length == 0) return;

    [storage beginEditing];

    NSColor *fg = [NSColor colorWithRed:0.86 green:0.88 blue:0.91 alpha:1.0];
    [storage addAttribute:NSForegroundColorAttributeName value:fg range:fullRange];

    NSArray<NSArray *> *rules = @[
        @[@"\\b(NS[A-Z][a-zA-Z0-9_]*|CG[A-Z][a-zA-Z0-9_]*|BOOL|id|SEL|IMP|Class|instancetype|void|int|char|long|float|double|unsigned|const|static|struct)\\b",
          [NSColor colorWithRed:0.38 green:0.78 blue:0.88 alpha:1.0]],

        @[@"\\b(if|else|for|while|do|switch|case|default|break|continue|return|sizeof|typedef|enum|self|super|nil|Nil|YES|NO)\\b",
          [NSColor colorWithRed:0.78 green:0.47 blue:0.86 alpha:1.0]],

        @[@"@[a-zA-Z_]+",
          [NSColor colorWithRed:0.92 green:0.44 blue:0.48 alpha:1.0]],

        @[@"#\\s*[a-zA-Z]+.*",
          [NSColor colorWithRed:0.88 green:0.62 blue:0.38 alpha:1.0]],

        @[@"@?\"([^\"\\\\]|\\\\.)*\"",
          [NSColor colorWithRed:0.59 green:0.76 blue:0.47 alpha:1.0]],

        @[@"//.*|/\\*[\\s\\S]*?\\*/",
          [NSColor colorWithRed:0.45 green:0.49 blue:0.55 alpha:1.0]]
    ];

    for (NSArray *rule in rules) {
        NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:rule[0] options:0 error:nil];
        [regex enumerateMatchesInString:text options:0 range:fullRange usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
            [storage addAttribute:NSForegroundColorAttributeName value:rule[1] range:match.range];
        }];
    }

    [storage endEditing];
}

@end

