#import <Cocoa/Cocoa.h>
#import "LucidSyntax.h"
#import "LucidHighlighter.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^SyntaxScopePaintBlock)(NSString *scope, NSRange range);

/// AppKit bridge: syntax registry, theme and text-storage highlighting.
@interface Syntax : NSObject

/// Re-highlights the whole text storage.
+ (void)highlight:(nullable NSTextStorage *)storage
         fileName:(nullable NSString *)fileName;

/// Re-highlights a line-aligned range.  The range must start at the beginning
/// of the document for multi-line state to be correct.
+ (void)highlight:(nullable NSTextStorage *)storage
         fileName:(nullable NSString *)fileName
            range:(NSRange)range;

/// Reports syntax scopes for an immutable string without touching AppKit state.
+ (void)highlightString:(NSString *)text
               fileName:(nullable NSString *)fileName
                  paint:(SyntaxScopePaintBlock)paint;

/// Creates a queue-confined incremental highlighting session for a file.
+ (nullable LucidIncrementalHighlighter *)incrementalHighlighterForFileName:(nullable NSString *)fileName;

/// Resolves a syntax by file name (base name, then extension).
+ (nullable LucidSyntax *)syntaxForFileName:(nullable NSString *)fileName;

/// Resolves a registered syntax by its top-level scope, used for embedded
/// regions such as Markdown fenced code blocks.
+ (nullable LucidSyntax *)syntaxForScope:(nullable NSString *)scope;

+ (NSColor *)defaultColor;
+ (NSColor *)backgroundColor;
+ (nullable NSColor *)colorForScope:(NSString *)scope;

@end

NS_ASSUME_NONNULL_END
