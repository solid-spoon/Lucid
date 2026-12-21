//
//  LucidSyntax.h
//  Lucid
//
//  Lucid syntax definition model and parser.
//
//  A .lucid-syntax file is a UTF-8, line-oriented description of a
//  highlighting grammar.  The format is documented in docs/SYNTAX_FORMAT.md.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, LucidRuleAction) {
    LucidRuleActionNone = 0,
    LucidRuleActionPush,
    LucidRuleActionSet,
    LucidRuleActionPop,
};

@class LucidContext;
@class LucidSyntax;

/// A single matcher inside a context.
@interface LucidRule : NSObject {
@private
    NSRegularExpression *_regex;
    NSString *_scope;
    NSDictionary<NSNumber *, NSString *> *_captures;
    LucidRuleAction _action;
    NSString *_targetContext;
    BOOL _isRegion;
    NSString *_metaScope;
    NSString *_beginScope;
    NSString *_endScope;
    NSDictionary<NSNumber *, NSString *> *_endCaptures;
    NSRegularExpression *_endRegex;
    NSString *_endPattern;
    NSUInteger _endRefGroup;
    unichar _escapeChar;
    NSString *_escapeScope;
    NSString *_contentContext;
    NSString *_embedScope;
    BOOL _lineScoped;
    BOOL _continuation;
    unichar _continuationChar;
    NSUInteger _sourceLine;
    NSUInteger _embedRefGroup;
    __weak LucidSyntax *_owner;
}

/// Compiled matcher.  For a region this is the begin pattern.
@property (nonatomic, strong, nullable) NSRegularExpression *regex;

/// Scope applied to the whole match.  Nil means "no scope".
@property (nonatomic, copy, nullable) NSString *scope;

/// 1-based capture group -> scope.
@property (nonatomic, copy, nullable) NSDictionary<NSNumber *, NSString *> *captures;

@property (nonatomic, assign) LucidRuleAction action;

/// Context name for push/set actions.
@property (nonatomic, copy, nullable) NSString *targetContext;

// ---- Region rules ---------------------------------------------------------

@property (nonatomic, assign) BOOL isRegion;

/// Scope painted over the entire region (including delimiters).
@property (nonatomic, copy, nullable) NSString *metaScope;

/// Scope for the begin delimiter.  Falls back to metaScope.
@property (nonatomic, copy, nullable) NSString *beginScope;

/// Scope for the end delimiter.  Falls back to metaScope.
@property (nonatomic, copy, nullable) NSString *endScope;

/// 1-based capture group -> scope, applied to the end delimiter.
@property (nonatomic, copy, nullable) NSDictionary<NSNumber *, NSString *> *endCaptures;

/// Compiled end pattern.  Nil for line-scoped regions whose end is "$".
@property (nonatomic, strong, nullable) NSRegularExpression *endRegex;

/// Original end pattern, needed for diagnostics and dynamic backreferences.
@property (nonatomic, copy, nullable) NSString *endPattern;

/// If non-zero, the text captured by this group in the begin match replaces
/// the "\1" placeholder in the end pattern.
@property (nonatomic, assign) NSUInteger endRefGroup;

/// Character that escapes the end delimiter.  Zero disables auto escapes.
@property (nonatomic, assign) unichar escapeChar;

/// Scope used by automatic escape rules.  Defaults to
/// "constant.character.escape".
@property (nonatomic, copy, nullable) NSString *escapeScope;

/// Optional context whose rules are active inside the region.
@property (nonatomic, copy, nullable) NSString *contentContext;

/// Optional syntax scope to embed inside the region (for example source.c).
@property (nonatomic, copy, nullable) NSString *embedScope;

/// Region ends at the end of every line.
@property (nonatomic, assign) BOOL lineScoped;

/// Keep a line-scoped region open when the line ends with continuationChar.
@property (nonatomic, assign) BOOL continuation;

@property (nonatomic, assign) unichar continuationChar;

/// If non-zero, the text captured by this group in the begin match selects
/// the embedded syntax (for example a Markdown fence language).
@property (nonatomic, assign) NSUInteger embedRefGroup;

/// Syntax definition that owns this rule.  Used to resolve pushed contexts
/// inside embedded syntaxes.
@property (nonatomic, weak, nullable) LucidSyntax *owner;

/// Source line for diagnostics.
@property (nonatomic, assign) NSUInteger sourceLine;

@end

/// An ordered collection of rules.
@interface LucidContext : NSObject {
@private
    NSString *_name;
    NSArray<LucidRule *> *_rules;
    NSRegularExpression *_combinedRegex;
    NSArray<NSNumber *> *_combinedGroupIndexes;
    BOOL _combinedBuilt;
    __weak LucidSyntax *_owner;
}

@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, strong, readonly) NSArray<LucidRule *> *rules;

/// Syntax definition that compiled this context.
@property (nonatomic, weak, nullable) LucidSyntax *owner;

- (instancetype)initWithName:(NSString *)name rules:(NSArray<LucidRule *> *)rules NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// Lazily built alternation of all rule patterns.  Nil when the context
/// cannot use the fast path (named groups, backreferences, or a compile error).
@property (nonatomic, strong, readonly, nullable) NSRegularExpression *combinedRegex;

/// Group index of each rule's named wrapper in combinedRegex, or NSNotFound.
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *combinedGroupIndexes;

/// Returns the rule index that produced a combined match, or NSNotFound.
- (NSInteger)ruleIndexForCombinedMatch:(NSTextCheckingResult *)match;

@end

/// A parsed syntax definition.
@interface LucidSyntax : NSObject {
@private
    NSMutableArray<NSString *> *_warnings;
    NSString *_name;
    NSString *_scope;
    NSArray<NSString *> *_fileExtensions;
    NSArray<NSString *> *_fileNames;
    NSInteger _priority;
    NSString *_firstLinePattern;
    NSRegularExpression *_firstLineRegex;
    BOOL _hidden;
    NSURL *_sourceURL;
    NSDictionary<NSString *, LucidContext *> *_contexts;
    LucidContext *_mainContext;
    NSArray<LucidSyntax *> *_includedSyntaxes;
}

@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *scope;
@property (nonatomic, copy, readonly) NSArray<NSString *> *fileExtensions;
@property (nonatomic, copy, readonly) NSArray<NSString *> *fileNames;
@property (nonatomic, assign, readonly) NSInteger priority;
@property (nonatomic, copy, readonly, nullable) NSString *firstLinePattern;
@property (nonatomic, strong, readonly, nullable) NSRegularExpression *firstLineRegex;
@property (nonatomic, assign, readonly) BOOL hidden;
@property (nonatomic, copy, readonly, nullable) NSURL *sourceURL;
@property (nonatomic, strong, readonly) NSDictionary<NSString *, LucidContext *> *contexts;
@property (nonatomic, strong, readonly) LucidContext *mainContext;
@property (nonatomic, copy, readonly) NSArray<NSString *> *warnings;

+ (nullable instancetype)syntaxWithContentsOfURL:(NSURL *)url;
+ (nullable instancetype)syntaxWithString:(NSString *)source baseURL:(nullable NSURL *)baseURL;

- (nullable LucidContext *)contextNamed:(NSString *)name;

@end

NS_ASSUME_NONNULL_END
