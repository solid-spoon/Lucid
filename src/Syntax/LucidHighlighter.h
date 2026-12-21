//
//  LucidHighlighter.h
//  Lucid
//
//  Foundation-only highlighting engine.  It walks a line-oriented context
//  stack and reports scopes to a paint callback; it knows nothing about
//  AppKit colors or text storage.
//

#import <Foundation/Foundation.h>
#import "LucidSyntax.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^LucidPaintBlock)(NSString * _Nullable scope, NSRange range);

/// Resolves a top-level syntax scope to a syntax definition.  Used by regions
/// with `embed=scope` and dynamic fenced-code regions (for example Markdown).
@protocol LucidSyntaxResolving <NSObject>
- (nullable LucidSyntax *)syntaxForScope:(NSString *)scope;
@end

/// Immutable lexer state at a line boundary (the open context stack).
@interface LucidState : NSObject {
@private
    NSArray *_frames;
    NSString *_signature;
}

@property (nonatomic, copy, readonly) NSString *signature;

+ (instancetype)initialState;
- (BOOL)isEquivalentToState:(nullable LucidState *)other;

@end

@interface LucidHighlighter : NSObject {
@private
    LucidSyntax *_syntax;
    __weak id<LucidSyntaxResolving> _syntaxResolver;
    NSMutableDictionary<NSString *, id> *_regionTemplates;
}

@property (nonatomic, strong, readonly) LucidSyntax *syntax;

/// Optional resolver used by regions with `embed=scope` or `embed_ref=N`
/// (for example a Markdown fence with a language tag).
@property (nonatomic, weak, nullable) id<LucidSyntaxResolving> syntaxResolver;

- (instancetype)initWithSyntax:(LucidSyntax *)syntax;

/// Matches the first line against the syntax's first_line_match pattern.
+ (BOOL)syntax:(LucidSyntax *)syntax matchesFirstLine:(nullable NSString *)firstLine;

- (LucidState *)initialState;

/// Highlights whole lines.  `range` is expanded to line boundaries; `state`
/// must describe the context stack at the start of the first line.
/// Returns the state at the end of the last processed line.
- (LucidState *)highlightString:(NSString *)text
                         range:(NSRange)range
                         state:(LucidState *)state
                         paint:(nullable LucidPaintBlock)paint;

@end

NS_ASSUME_NONNULL_END
