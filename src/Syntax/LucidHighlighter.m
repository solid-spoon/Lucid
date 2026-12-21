//
//  LucidHighlighter.m
//  Lucid
//

#import "LucidHighlighter.h"

static void LucidPaintLocalRange(LucidPaintBlock paint,
                                 NSUInteger base,
                                 NSString *scope,
                                 NSRange localRange) {
    if (!paint || scope.length == 0 || localRange.length == 0) return;
    paint(scope, NSMakeRange(base + localRange.location, localRange.length));
}

static NSString *LucidEmbedScopeForName(NSString *name) {
    NSString *lower = name.lowercaseString;
    if (lower.length == 0) return nil;
    if ([lower rangeOfString:@"."].location != NSNotFound) return lower;

    NSSet<NSString *> *c = [NSSet setWithObjects:@"c", @"h", nil];
    if ([c containsObject:lower]) return @"source.c";

    NSSet<NSString *> *cpp = [NSSet setWithObjects:@"c++", @"cpp", @"cc", @"cxx",
                              @"h++", @"hpp", @"hh", nil];
    if ([cpp containsObject:lower]) return @"source.c++";

    NSSet<NSString *> *objc = [NSSet setWithObjects:@"objc", @"objective-c", @"objectivec",
                               @"m", nil];
    if ([objc containsObject:lower]) return @"source.objc";

    NSSet<NSString *> *objcpp = [NSSet setWithObjects:@"objc++", @"objective-c++",
                                 @"objectivec++", @"mm", nil];
    if ([objcpp containsObject:lower]) return @"source.objc++";

    NSSet<NSString *> *markdown = [NSSet setWithObjects:@"md", @"markdown", nil];
    if ([markdown containsObject:lower]) return @"text.html.markdown";

    NSSet<NSString *> *yaml = [NSSet setWithObjects:@"yaml", @"yml", nil];
    if ([yaml containsObject:lower]) return @"source.yaml";

    NSSet<NSString *> *make = [NSSet setWithObjects:@"make", @"makefile", @"mk", nil];
    if ([make containsObject:lower]) return @"source.makefile";

    NSSet<NSString *> *gitconfig = [NSSet setWithObjects:@"gitconfig", @"git-config", nil];
    if ([gitconfig containsObject:lower]) return @"source.git-config";

    return nil;
}

#pragma mark - Private model

@interface LucidFrame : NSObject {
    LucidContext *_matchContext;
    LucidRule *_endRule;
    NSString *_metaScope;
    NSString *_signature;
    BOOL _lineScoped;
    BOOL _continuation;
    unichar _continuationChar;
}
@property (nonatomic, strong, readonly) LucidContext *matchContext;
@property (nonatomic, strong, readonly, nullable) LucidRule *endRule;
@property (nonatomic, copy, readonly, nullable) NSString *metaScope;
@property (nonatomic, copy, readonly) NSString *signature;
@property (nonatomic, assign, readonly) BOOL lineScoped;
@property (nonatomic, assign, readonly) BOOL continuation;
@property (nonatomic, assign, readonly) unichar continuationChar;

- (instancetype)initWithContext:(LucidContext *)context;
- (instancetype)initWithRegionContext:(LucidContext *)context
                              endRule:(LucidRule *)endRule
                            metaScope:(nullable NSString *)metaScope
                           lineScoped:(BOOL)lineScoped
                         continuation:(BOOL)continuation
                     continuationChar:(unichar)continuationChar
                            signature:(NSString *)signature;
@end

@interface LucidHighlightBatch ()
@property (nonatomic, copy, readwrite) NSData *spanData;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *scopes;
@property (nonatomic, assign, readwrite) NSRange changedRange;
@property (nonatomic, assign, readwrite) NSUInteger scannedLineCount;
@end

@implementation LucidHighlightBatch
@end

@interface LucidCachedLine : NSObject
@property (nonatomic, assign) NSUInteger length;
@property (nonatomic, strong) LucidState *endState;
@property (nonatomic, copy) NSData *spanData;
@end

@implementation LucidCachedLine
@end

@interface LucidIncrementalHighlighter ()
@property (nonatomic, strong) LucidSyntax *syntax;
@property (nonatomic, strong) LucidHighlighter *highlighter;
@property (nonatomic, strong) NSMutableArray<LucidCachedLine *> *lines;
@property (nonatomic, strong) NSMutableData *lineOffsets;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *scopeIDs;
@property (nonatomic, strong) NSMutableArray<NSString *> *scopes;
@property (nonatomic, copy, nullable) NSString *cachedText;
@property (nonatomic, weak, nullable) id<LucidSyntaxResolving> syntaxResolver;
@end

static NSError *LucidHighlightCacheError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"LucidHighlightCacheError"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static void LucidAppendSpanData(NSMutableData *target,
                                NSData *source,
                                NSUInteger baseOffset) {
    if (source.length == 0) return;
    NSUInteger count = source.length / sizeof(LucidHighlightSpan);
    const LucidHighlightSpan *sourceSpans = source.bytes;
    for (NSUInteger index = 0; index < count; index++) {
        LucidHighlightSpan span = sourceSpans[index];
        span.range.location += baseOffset;
        [target appendBytes:&span length:sizeof(span)];
    }
}

@implementation LucidIncrementalHighlighter

- (instancetype)initWithSyntax:(LucidSyntax *)syntax
                 syntaxResolver:(nullable id<LucidSyntaxResolving>)syntaxResolver {
    self = [super init];
    if (self) {
        _syntax = syntax;
        _syntaxResolver = syntaxResolver;
        _highlighter = [[LucidHighlighter alloc] initWithSyntax:syntax];
        _highlighter.syntaxResolver = syntaxResolver;
        _lines = [NSMutableArray array];
        _lineOffsets = [NSMutableData dataWithLength:sizeof(NSUInteger)];
        _scopeIDs = [NSMutableDictionary dictionary];
        _scopes = [NSMutableArray array];
    }
    return self;
}

- (NSUInteger)lineIndexForOffset:(NSUInteger)offset {
    NSUInteger count = self.lines.count;
    if (count == 0) return 0;

    const NSUInteger *offsets = self.lineOffsets.bytes;
    NSUInteger low = 0;
    NSUInteger high = count;
    while (low < high) {
        NSUInteger middle = low + (high - low) / 2;
        if (offsets[middle] <= offset) low = middle + 1;
        else high = middle;
    }
    return low == 0 ? 0 : MIN(low - 1, count - 1);
}

- (NSUInteger)boundaryIndexForOffset:(NSUInteger)offset {
    NSUInteger count = self.lines.count;
    const NSUInteger *offsets = self.lineOffsets.bytes;
    NSUInteger low = 0;
    NSUInteger high = count + 1;
    while (low < high) {
        NSUInteger middle = low + (high - low) / 2;
        if (offsets[middle] < offset) low = middle + 1;
        else high = middle;
    }
    return low <= count && offsets[low] == offset ? low : NSNotFound;
}

- (nullable NSNumber *)scopeIDForName:(NSString *)name {
    NSNumber *existing = self.scopeIDs[name];
    if (existing) return existing;
    if (self.scopes.count >= UINT8_MAX + 1) return nil;

    NSNumber *scopeID = @(self.scopes.count);
    self.scopeIDs[name] = scopeID;
    [self.scopes addObject:name];
    return scopeID;
}

- (nullable LucidHighlightBatch *)highlightVisibleText:(NSString *)text
                                           visibleRange:(NSRange)visibleRange
                                          shouldCancel:(nullable LucidCancellationBlock)shouldCancel
                                                   error:(NSError **)error {
    if (error) *error = nil;
    NSString *source = [text copy] ?: @"";
    if (source.length == 0) {
        LucidHighlightBatch *empty = [[LucidHighlightBatch alloc] init];
        empty.spanData = [NSData data];
        empty.scopes = [self.scopes copy];
        empty.changedRange = NSMakeRange(0, 0);
        empty.scannedLineCount = 0;
        return empty;
    }

    if (visibleRange.location > source.length) visibleRange.location = source.length;
    if (visibleRange.length > source.length - visibleRange.location) {
        visibleRange.length = source.length - visibleRange.location;
    }
    if (visibleRange.length == 0) visibleRange = NSMakeRange(0, MIN(source.length, 1));

    NSUInteger visibleEnd = NSMaxRange(visibleRange);
    NSUInteger cursor = 0;
    NSUInteger lineCount = 0;
    LucidState *state = [self.highlighter initialState];
    NSMutableData *spans = [NSMutableData data];
    __block BOOL scopeOverflow = NO;

    while (cursor < visibleEnd) {
        if (shouldCancel && shouldCancel()) return nil;
        NSRange lineRange = [source lineRangeForRange:NSMakeRange(cursor, 0)];
        if (lineRange.length == 0 || lineRange.location != cursor) break;
        state = [self.highlighter highlightString:source
                                           range:lineRange
                                           state:state
                                      shouldCancel:shouldCancel
                                           paint:^(NSString *scope, NSRange range) {
            NSRange intersection = NSIntersectionRange(range, visibleRange);
            if (scope.length == 0 || intersection.length == 0) return;
            NSNumber *scopeID = [self scopeIDForName:scope];
            if (!scopeID) {
                scopeOverflow = YES;
                return;
            }
            LucidHighlightSpan span = {intersection, scopeID.unsignedCharValue};
            [spans appendBytes:&span length:sizeof(span)];
        }];
        if (shouldCancel && shouldCancel()) return nil;
        if (scopeOverflow) {
            if (error) *error = LucidHighlightCacheError(1, @"The syntax uses more than 256 distinct scopes.");
            return nil;
        }
        lineCount++;
        cursor = NSMaxRange(lineRange);
    }

    LucidHighlightBatch *batch = [[LucidHighlightBatch alloc] init];
    batch.spanData = spans;
    batch.scopes = [self.scopes copy];
    batch.changedRange = visibleRange;
    batch.scannedLineCount = lineCount;
    return batch;
}

- (nullable LucidHighlightBatch *)updateText:(NSString *)text
                                  editedRange:(NSRange)editedRange
                               changeInLength:(NSInteger)changeInLength
                                  shouldCancel:(nullable LucidCancellationBlock)shouldCancel
                                        error:(NSError **)error {
    if (error) *error = nil;
    if (shouldCancel && shouldCancel()) return nil;
    NSString *source = [text copy] ?: @"";
    NSString *oldText = self.cachedText;
    BOOL fullRebuild = !oldText || editedRange.location == NSNotFound ||
        editedRange.location > oldText.length ||
        editedRange.length > oldText.length - editedRange.location;

    NSUInteger replacementLength = 0;
    if (!fullRebuild) {
        NSInteger signedReplacementLength = (NSInteger)editedRange.length + changeInLength;
        if (signedReplacementLength < 0 ||
            (NSUInteger)signedReplacementLength > source.length ||
            editedRange.location > source.length - (NSUInteger)signedReplacementLength ||
            oldText.length - editedRange.length + (NSUInteger)signedReplacementLength != source.length) {
            fullRebuild = YES;
        } else {
            replacementLength = (NSUInteger)signedReplacementLength;
        }
    }

    NSUInteger oldLineCount = self.lines.count;
    NSUInteger startLine = fullRebuild ? 0 : [self lineIndexForOffset:editedRange.location];
    NSUInteger startOffset = fullRebuild || oldLineCount == 0
        ? 0
        : ((const NSUInteger *)self.lineOffsets.bytes)[startLine];
    NSUInteger newReplacementEnd = fullRebuild
        ? 0
        : editedRange.location + replacementLength;

    NSMutableArray<LucidCachedLine *> *scannedLines = [NSMutableArray array];
    NSMutableData *changedSpans = [NSMutableData data];
    LucidState *state = (!fullRebuild && startLine > 0)
        ? self.lines[startLine - 1].endState
        : [self.highlighter initialState];

    NSUInteger cursor = startOffset;
    NSUInteger scannedLineCount = 0;
    NSUInteger convergedBoundary = NSNotFound;
    __block BOOL scopeOverflow = NO;

    while (cursor < source.length) {
        NSRange lineRange = [source lineRangeForRange:NSMakeRange(cursor, 0)];
        if (lineRange.length == 0 || lineRange.location != cursor) break;

        NSMutableData *lineSpans = [NSMutableData data];
        NSUInteger lineBase = cursor;
        state = [self.highlighter highlightString:source
                                            range:lineRange
                                            state:state
                                       shouldCancel:shouldCancel
                                            paint:^(NSString *scope, NSRange range) {
            if (scope.length == 0 || range.length == 0) return;
            NSNumber *scopeID = [self scopeIDForName:scope];
            if (!scopeID) {
                scopeOverflow = YES;
                return;
            }
            LucidHighlightSpan span = {range, scopeID.unsignedCharValue};
            LucidHighlightSpan localSpan = span;
            localSpan.range.location -= lineBase;
            [lineSpans appendBytes:&localSpan length:sizeof(localSpan)];
            [changedSpans appendBytes:&span length:sizeof(span)];
        }];
        if (shouldCancel && shouldCancel()) return nil;
        if (scopeOverflow) {
            if (error) *error = LucidHighlightCacheError(1, @"The syntax uses more than 256 distinct scopes.");
            return nil;
        }

        LucidCachedLine *cachedLine = [[LucidCachedLine alloc] init];
        cachedLine.length = lineRange.length;
        cachedLine.endState = state;
        cachedLine.spanData = lineSpans;
        [scannedLines addObject:cachedLine];
        scannedLineCount++;
        cursor = NSMaxRange(lineRange);

        if (!fullRebuild && cursor >= newReplacementEnd) {
            NSInteger mappedOldBoundary = (NSInteger)cursor - changeInLength;
            if (mappedOldBoundary >= 0 && (NSUInteger)mappedOldBoundary <= oldText.length) {
                NSUInteger boundary = [self boundaryIndexForOffset:(NSUInteger)mappedOldBoundary];
                if (boundary != NSNotFound && boundary > startLine &&
                    [self.lines[boundary - 1].endState isEquivalentToState:state]) {
                    convergedBoundary = boundary;
                    break;
                }
            }
        }
    }

    if (cursor < source.length && !fullRebuild && scannedLineCount == 0) {
        fullRebuild = YES;
        return [self updateText:source
                    editedRange:NSMakeRange(NSNotFound, 0)
                 changeInLength:0
                  shouldCancel:shouldCancel
                          error:error];
    }

    NSMutableArray<LucidCachedLine *> *updatedLines = [NSMutableArray array];
    if (!fullRebuild && startLine > 0) {
        [updatedLines addObjectsFromArray:[self.lines subarrayWithRange:NSMakeRange(0, startLine)]];
    }
    [updatedLines addObjectsFromArray:scannedLines];
    if (convergedBoundary != NSNotFound && convergedBoundary < oldLineCount) {
        [updatedLines addObjectsFromArray:[self.lines
            subarrayWithRange:NSMakeRange(convergedBoundary, oldLineCount - convergedBoundary)]];
    }

    BOOL lineCountChanged = updatedLines.count != oldLineCount;
    NSUInteger finalLength = 0;
    for (LucidCachedLine *line in updatedLines) finalLength += line.length;
    if (finalLength != source.length) {
        if (error) *error = LucidHighlightCacheError(2, @"The incremental line cache does not match the document length.");
        return nil;
    }

    NSMutableData *offsets = [NSMutableData dataWithLength:(updatedLines.count + 1) * sizeof(NSUInteger)];
    NSUInteger *offsetValues = offsets.mutableBytes;
    NSUInteger offset = 0;
    for (NSUInteger index = 0; index < updatedLines.count; index++) {
        offsetValues[index] = offset;
        offset += updatedLines[index].length;
    }
    offsetValues[updatedLines.count] = offset;

    NSRange changedRange = NSMakeRange(startOffset, cursor >= startOffset ? cursor - startOffset : 0);
    if (lineCountChanged) {
        changedRange.length = source.length - MIN(startOffset, source.length);
        NSUInteger suffixStart = scannedLines.count > 0 ? startLine + scannedLines.count : startLine;
        NSUInteger suffixOffset = offsetValues[MIN(suffixStart, updatedLines.count)];
        for (NSUInteger index = suffixStart; index < updatedLines.count; index++) {
            LucidAppendSpanData(changedSpans, updatedLines[index].spanData, suffixOffset);
            suffixOffset += updatedLines[index].length;
        }
    }

    self.lines = updatedLines;
    self.lineOffsets = offsets;
    self.cachedText = source;

    LucidHighlightBatch *batch = [[LucidHighlightBatch alloc] init];
    batch.spanData = changedSpans;
    batch.scopes = [self.scopes copy];
    batch.changedRange = changedRange;
    batch.scannedLineCount = scannedLineCount;
    return batch;
}

@end


static NSString *LucidEffectiveMetaScope(NSArray<LucidFrame *> *stack) {
    for (NSInteger i = (NSInteger)stack.count - 1; i >= 0; i--) {
        LucidFrame *frame = [stack objectAtIndex:(NSUInteger)i];
        if (frame.metaScope.length > 0) return frame.metaScope;
    }
    return nil;
}

@implementation LucidFrame
@synthesize matchContext = _matchContext;
@synthesize endRule = _endRule;
@synthesize metaScope = _metaScope;
@synthesize signature = _signature;
@synthesize lineScoped = _lineScoped;
@synthesize continuation = _continuation;
@synthesize continuationChar = _continuationChar;

- (instancetype)initWithContext:(LucidContext *)context {
    self = [super init];
    if (self) {
        _matchContext = context;
        _signature = [[NSString alloc] initWithFormat:@"C:%@", context.name ?: @"?"];
    }
    return self;
}

- (instancetype)initWithRegionContext:(LucidContext *)context
                              endRule:(LucidRule *)endRule
                            metaScope:(nullable NSString *)metaScope
                           lineScoped:(BOOL)lineScoped
                         continuation:(BOOL)continuation
                     continuationChar:(unichar)continuationChar
                            signature:(NSString *)signature {
    self = [super init];
    if (self) {
        _matchContext = context;
        _endRule = endRule;
        _metaScope = [metaScope copy];
        _lineScoped = lineScoped;
        _continuation = continuation;
        _continuationChar = continuationChar;
        _signature = [signature copy];
    }
    return self;
}
@end

@interface LucidRegionTemplate : NSObject {
    LucidContext *_context;
    LucidRule *_endRule;
}
@property (nonatomic, strong) LucidContext *context;
@property (nonatomic, strong) LucidRule *endRule;
@end

@implementation LucidRegionTemplate
@synthesize context = _context;
@synthesize endRule = _endRule;
@end

@interface LucidState ()
- (instancetype)initWithFrames:(NSArray *)frames;
- (NSArray *)framesForEngine;
@end

@implementation LucidState
@synthesize signature = _signature;

+ (instancetype)initialState {
    return [[LucidState alloc] initWithFrames:@[]];
}

- (instancetype)initWithFrames:(NSArray *)frames {
    self = [super init];
    if (self) {
        _frames = [frames copy];
        NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:_frames.count];
        for (LucidFrame *frame in _frames) {
            [parts addObject:frame.signature];
        }
        _signature = [parts componentsJoinedByString:@"\x1F"];
    }
    return self;
}

- (NSArray *)framesForEngine {
    return _frames;
}

- (BOOL)isEquivalentToState:(nullable LucidState *)other {
    if (!other) return NO;
    return [self.signature isEqualToString:other.signature] &&
           self.signature.length == other.signature.length;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<LucidState: %@>", self.signature];
}
@end

#pragma mark - Highlighter

@interface LucidHighlighter ()
- (nullable LucidFrame *)frameForContextName:(NSString *)name
                                       owner:(nullable LucidSyntax *)owner;
- (nullable LucidRegionTemplate *)regionTemplateForRule:(LucidRule *)rule
                                                refText:(nullable NSString *)refText
                                              embedName:(nullable NSString *)embedName;
- (nullable LucidFrame *)regionFrameForRule:(LucidRule *)rule
                                      match:(NSTextCheckingResult *)match
                                       line:(NSString *)line;
- (nullable LucidFrame *)pushedFrameForRule:(LucidRule *)rule;
- (nullable LucidRule *)nextRuleForContext:(LucidContext *)context
                                      line:(NSString *)line
                                      from:(NSUInteger)pos
                                     match:(NSTextCheckingResult **)outMatch;
@end

@implementation LucidHighlighter

@synthesize syntax = _syntax;
@synthesize syntaxResolver = _syntaxResolver;

- (instancetype)initWithSyntax:(LucidSyntax *)syntax {
    self = [super init];
    if (self) {
        _syntax = syntax;
        _regionTemplates = [NSMutableDictionary dictionary];
    }
    return self;
}

+ (BOOL)syntax:(LucidSyntax *)syntax matchesFirstLine:(nullable NSString *)firstLine {
    NSRegularExpression *regex = syntax.firstLineRegex;
    if (!regex) return NO;
    NSString *line = firstLine ?: @"";
    NSRange newline = [line rangeOfString:@"\n"];
    if (newline.location != NSNotFound) line = [line substringToIndex:newline.location];
    if (line.length == 0) return NO;
    return [regex rangeOfFirstMatchInString:line
                                    options:0
                                      range:NSMakeRange(0, line.length)].location != NSNotFound;
}

- (LucidState *)initialState {
    return [LucidState initialState];
}

- (nullable LucidFrame *)frameForContextName:(NSString *)name
                                       owner:(nullable LucidSyntax *)owner {
    if (name.length == 0) return nil;
    LucidContext *context = [owner contextNamed:name];
    if (!context) context = [self.syntax contextNamed:name];
    if (!context) return nil;
    return [[LucidFrame alloc] initWithContext:context];
}

- (nullable LucidFrame *)pushedFrameForRule:(LucidRule *)rule {
    if (rule.targetContext.length == 0) return nil;
    LucidSyntax *owner = rule.owner ?: self.syntax;
    return [self frameForContextName:rule.targetContext owner:owner];
}

- (nullable LucidRegionTemplate *)regionTemplateForRule:(LucidRule *)rule
                                                refText:(nullable NSString *)refText
                                              embedName:(nullable NSString *)embedName {
    NSString *ruleID = [NSString stringWithFormat:@"%@", rule];
    NSString *key = ruleID;
    if (rule.endRefGroup > 0 || rule.embedRefGroup > 0) {
        key = [NSString stringWithFormat:@"%@\x1F%@\x1F%@",
               ruleID, refText ?: @"", embedName ?: @""];
    }

    LucidRegionTemplate *cached = [_regionTemplates objectForKey:key];
    if (cached) return cached;

    LucidSyntax *owner = rule.owner ?: self.syntax;

    NSRegularExpression *endRegex = rule.endRegex;
    if (rule.endRefGroup > 0) {
        NSString *pattern = rule.endPattern ?: @"(?!x)x";
        NSString *escapedRef = [NSRegularExpression escapedPatternForString:refText ?: @""];
        NSString *expanded = [pattern stringByReplacingOccurrencesOfString:@"\\1"
                                                                withString:escapedRef];
        NSError *error = nil;
        endRegex = [NSRegularExpression regularExpressionWithPattern:expanded
                                                             options:NSRegularExpressionUseUnixLineSeparators
                                                               error:&error];
        if (!endRegex) {
            NSLog(@"LucidHighlighter: invalid dynamic end pattern '%@': %@",
                  expanded, error.localizedDescription);
            endRegex = [NSRegularExpression regularExpressionWithPattern:@"(?!x)x"
                                                                 options:0
                                                                   error:NULL];
        }
    }
    if (!endRegex) {
        endRegex = [NSRegularExpression regularExpressionWithPattern:@"$"
                                                             options:NSRegularExpressionUseUnixLineSeparators
                                                               error:NULL];
    }

    LucidRule *endRule = [[LucidRule alloc] init];
    endRule.regex = endRegex;
    endRule.scope = rule.endScope ?: rule.metaScope;
    endRule.captures = rule.endCaptures;
    endRule.action = LucidRuleActionPop;
    endRule.sourceLine = rule.sourceLine;
    endRule.owner = owner;

    NSMutableArray<LucidRule *> *allRules = [NSMutableArray arrayWithObject:endRule];

    if (rule.contentContext.length > 0) {
        LucidContext *content = [owner contextNamed:rule.contentContext];
        if (!content) content = [self.syntax contextNamed:rule.contentContext];
        if (content) [allRules addObjectsFromArray:content.rules];
    }

    NSString *embedScope = rule.embedScope;
    if (embedScope.length == 0 && embedName.length > 0) {
        embedScope = LucidEmbedScopeForName(embedName);
    }
    if (embedScope.length > 0 && self.syntaxResolver) {
        LucidSyntax *embedded = [self.syntaxResolver syntaxForScope:embedScope];
        if (embedded.mainContext) {
            [allRules addObjectsFromArray:embedded.mainContext.rules];
        }
    }

    if (rule.escapeChar != 0) {
        unichar escape = rule.escapeChar;
        NSString *escapeString = [NSString stringWithCharacters:&escape length:1];
        NSString *escaped = [NSRegularExpression escapedPatternForString:escapeString];
        NSString *scope = rule.escapeScope ?: @"constant.character.escape";
        NSArray<NSString *> *patterns = @[
            [NSString stringWithFormat:@"%@.", escaped],
            [NSString stringWithFormat:@"%@$", escaped],
        ];
        for (NSString *pattern in patterns) {
            NSError *error = nil;
            NSRegularExpression *regex = [NSRegularExpression
                regularExpressionWithPattern:pattern
                                     options:NSRegularExpressionUseUnixLineSeparators
                                       error:&error];
            if (!regex) continue;
            LucidRule *escapeRule = [[LucidRule alloc] init];
            escapeRule.regex = regex;
            escapeRule.scope = scope;
            escapeRule.sourceLine = rule.sourceLine;
            escapeRule.owner = owner;
            [allRules addObject:escapeRule];
        }
    }

    LucidContext *matchContext = [[LucidContext alloc] initWithName:@"region"
                                                              rules:allRules];
    matchContext.owner = owner;
    LucidRegionTemplate *template = [[LucidRegionTemplate alloc] init];
    template.context = matchContext;
    template.endRule = endRule;
    [_regionTemplates setObject:template forKey:key];
    return template;
}

- (nullable LucidFrame *)regionFrameForRule:(LucidRule *)rule
                                      match:(NSTextCheckingResult *)match
                                       line:(NSString *)line {
    NSString *refText = nil;
    if (rule.endRefGroup > 0 && rule.endRefGroup < match.numberOfRanges) {
        NSRange range = [match rangeAtIndex:(NSUInteger)rule.endRefGroup];
        if (range.location != NSNotFound) refText = [line substringWithRange:range];
    }
    NSString *embedName = nil;
    if (rule.embedRefGroup > 0 && rule.embedRefGroup < match.numberOfRanges) {
        NSRange range = [match rangeAtIndex:(NSUInteger)rule.embedRefGroup];
        if (range.location != NSNotFound) embedName = [line substringWithRange:range];
    }

    LucidRegionTemplate *template = [self regionTemplateForRule:rule
                                                       refText:refText
                                                     embedName:embedName];
    if (!template) return nil;

    NSString *signature = [NSString stringWithFormat:@"R:%@:%@:%@:%@:%@:%@:%lu:%d:%d:%lu",
        [NSString stringWithFormat:@"%@", rule],
        refText ?: @"",
        embedName ?: @"",
        rule.endPattern ?: @"",
        rule.metaScope ?: @"",
        rule.contentContext ?: @"",
        (unsigned long)rule.escapeChar,
        rule.lineScoped,
        rule.continuation,
        (unsigned long)rule.continuationChar];
    return [[LucidFrame alloc] initWithRegionContext:template.context
                                             endRule:template.endRule
                                           metaScope:rule.metaScope
                                          lineScoped:rule.lineScoped
                                        continuation:rule.continuation
                                    continuationChar:rule.continuationChar
                                           signature:signature];
}

- (nullable LucidRule *)nextRuleForContext:(LucidContext *)context
                                      line:(NSString *)line
                                      from:(NSUInteger)pos
                                     match:(NSTextCheckingResult **)outMatch {
    NSArray<LucidRule *> *rules = context.rules;
    if (rules.count == 0 || pos >= line.length) return nil;

    NSRange searchRange = NSMakeRange(pos, line.length - pos);
    NSRegularExpression *combined = context.combinedRegex;
    if (combined) {
        NSTextCheckingResult *match = [combined firstMatchInString:line
                                                           options:0
                                                             range:searchRange];
        if (!match) {
            *outMatch = nil;
            return nil;
        }
        NSInteger index = [context ruleIndexForCombinedMatch:match];
        if (index != NSNotFound && index < (NSInteger)rules.count) {
            LucidRule *rule = [rules objectAtIndex:(NSUInteger)index];
            // Re-run the rule on the whole line: the combined regex only tells
            // us which rule matched first, while the individual result carries
            // the capture ranges and honours lookbehind before the match.
            NSTextCheckingResult *specific =
                [rule.regex firstMatchInString:line
                                       options:0
                                         range:NSMakeRange(0, line.length)];
            if (specific && specific.range.location == match.range.location) {
                *outMatch = specific;
                return rule;
            }
        }
        // Unexpected result: fall through to the deterministic slow path.
    }

    LucidRule *bestRule = nil;
    NSTextCheckingResult *bestMatch = nil;
    for (LucidRule *rule in rules) {
        NSTextCheckingResult *match = [rule.regex firstMatchInString:line
                                                             options:0
                                                               range:NSMakeRange(pos, line.length - pos)];
        if (!match) continue;
        if (!bestMatch || match.range.location < bestMatch.range.location) {
            bestRule = rule;
            bestMatch = match;
            if (match.range.location == pos) break;
        }
    }
    *outMatch = bestMatch;
    return bestRule;
}

- (LucidState *)highlightString:(NSString *)text
                         range:(NSRange)range
                         state:(LucidState *)state
                         paint:(nullable LucidPaintBlock)paint {
    return [self highlightString:text
                           range:range
                           state:state
                     shouldCancel:nil
                           paint:paint];
}

- (LucidState *)highlightString:(NSString *)text
                         range:(NSRange)range
                         state:(LucidState *)state
                    shouldCancel:(nullable LucidCancellationBlock)shouldCancel
                          paint:(nullable LucidPaintBlock)paint {
    if (!text || text.length == 0) return state ?: [LucidState initialState];

    NSUInteger textLength = text.length;
    if (range.length == 0 || range.location >= textLength) {
        return state ?: [LucidState initialState];
    }
    NSUInteger end = MIN(NSMaxRange(range), textLength);
    if (end == 0) return state ?: [LucidState initialState];

    NSRange firstLine = [text lineRangeForRange:NSMakeRange(range.location, 0)];
    NSRange lastLine = [text lineRangeForRange:NSMakeRange(end - 1, 0)];
    NSUInteger cursorLine = firstLine.location;
    NSUInteger endLimit = MIN(NSMaxRange(lastLine), textLength);
    if (cursorLine >= endLimit) return state ?: [LucidState initialState];

    NSMutableArray<LucidFrame *> *stack = [NSMutableArray array];
    if (state) [stack addObjectsFromArray:[state framesForEngine]];

    LucidContext *mainContext = self.syntax.mainContext;

    while (cursorLine < endLimit) {
        if (shouldCancel && shouldCancel()) break;
        NSRange lineRange = [text lineRangeForRange:NSMakeRange(cursorLine, 0)];
        if (lineRange.length == 0) break;
        NSUInteger lineEnd = MIN(NSMaxRange(lineRange), textLength);
        NSString *line = [text substringWithRange:NSMakeRange(cursorLine, lineEnd - cursorLine)];

        NSUInteger lineLength = line.length;
        NSUInteger contentLength = lineLength;
        while (contentLength > 0) {
            unichar c = [line characterAtIndex:contentLength - 1];
            if (c == '\n' || c == '\r') contentLength--;
            else break;
        }

        NSUInteger pos = 0;
        NSUInteger gapCursor = 0;
        NSUInteger guard = 0;

        while (pos < lineLength && guard++ < 200000) {
            if ((guard & 0xFF) == 0 && shouldCancel && shouldCancel()) {
                return [[LucidState alloc] initWithFrames:stack];
            }
            LucidFrame *topFrame = stack.lastObject;
            LucidContext *activeContext = topFrame ? topFrame.matchContext : mainContext;
            if (!activeContext) break;

            NSTextCheckingResult *match = nil;
            LucidRule *rule = [self nextRuleForContext:activeContext
                                                  line:line
                                                  from:pos
                                                 match:&match];
            if (!rule || !match) break;

            NSRange matchRange = match.range;
            if (matchRange.location == NSNotFound) break;
            if (matchRange.location < pos) {
                // Defensive: never move backwards.
                pos = matchRange.location + 1;
                continue;
            }

            NSString *currentMeta = LucidEffectiveMetaScope(stack);

            // A line-scoped region with continuation stays open at EOL.
            BOOL isEndRule = (topFrame && topFrame.endRule == rule);
            BOOL continuationAtEOL = topFrame &&
                topFrame.lineScoped &&
                topFrame.continuation &&
                isEndRule &&
                matchRange.location >= contentLength &&
                contentLength > 0 &&
                [line characterAtIndex:contentLength - 1] == topFrame.continuationChar;
            if (continuationAtEOL) {
                if (currentMeta && gapCursor < contentLength) {
                    LucidPaintLocalRange(paint, cursorLine, currentMeta,
                                         NSMakeRange(gapCursor, contentLength - gapCursor));
                }
                gapCursor = contentLength;
                break;
            }

            // Paint the gap before the match with the current meta scope.
            if (matchRange.location > gapCursor && currentMeta) {
                LucidPaintLocalRange(paint, cursorLine, currentMeta,
                                     NSMakeRange(gapCursor, matchRange.location - gapCursor));
            }

            if (matchRange.length == 0) {
                gapCursor = matchRange.location;
                BOOL changed = NO;

                if (rule.isRegion) {
                    // Zero-width region begin: unusual, advance to avoid loops.
                    LucidFrame *frame = [self regionFrameForRule:rule match:match line:line];
                    if (frame && stack.count < 128) {
                        [stack addObject:frame];
                        if (rule.action == LucidRuleActionPush) {
                            LucidFrame *pushed = [self pushedFrameForRule:rule];
                            if (pushed && stack.count < 128) [stack addObject:pushed];
                        }
                        changed = YES;
                    }
                } else if (rule.action == LucidRuleActionPop) {
                    if (stack.count > 0) {
                        [stack removeLastObject];
                        changed = YES;
                    }
                } else if (rule.action == LucidRuleActionPush) {
                    LucidFrame *pushed = [self pushedFrameForRule:rule];
                    if (pushed && stack.count < 128) {
                        [stack addObject:pushed];
                        changed = YES;
                    }
                } else if (rule.action == LucidRuleActionSet) {
                    LucidFrame *replacement = [self pushedFrameForRule:rule];
                    if (replacement) {
                        if (stack.count > 0) [stack replaceObjectAtIndex:stack.count - 1 withObject:replacement];
                        else [stack addObject:replacement];
                        changed = YES;
                    }
                }

                if (matchRange.location >= lineLength) break;
                pos = changed && rule.action == LucidRuleActionPop
                    ? matchRange.location
                    : matchRange.location + 1;
                if (pos <= matchRange.location) pos = matchRange.location;
                continue;
            }

            NSUInteger matchEnd = NSMaxRange(matchRange);

            // Effective base scope for the token.
            NSString *baseScope = nil;
            if (rule.isRegion) {
                baseScope = rule.beginScope ?: rule.metaScope ?: rule.scope ?: currentMeta;
            } else {
                baseScope = rule.scope ?: currentMeta;
            }
            LucidPaintLocalRange(paint, cursorLine, baseScope, matchRange);

            if (paint && rule.captures.count > 0) {
                NSArray<NSNumber *> *groups = [rule.captures.allKeys sortedArrayUsingComparator:
                    ^NSComparisonResult(NSNumber *a, NSNumber *b) {
                        return [a compare:b];
                    }];
                for (NSNumber *group in groups) {
                    NSUInteger index = group.unsignedIntegerValue;
                    if (index >= match.numberOfRanges) continue;
                    NSRange captured = [match rangeAtIndex:index];
                    if (captured.location == NSNotFound || captured.length == 0) continue;
                    NSRange intersection = NSIntersectionRange(captured, matchRange);
                    if (intersection.length == 0) continue;
                    NSString *scope = [rule.captures objectForKey:group];
                    LucidPaintLocalRange(paint, cursorLine, scope, intersection);
                }
            }

            if (rule.isRegion) {
                LucidFrame *frame = [self regionFrameForRule:rule match:match line:line];
                if (frame && stack.count < 128) {
                    [stack addObject:frame];
                    if (rule.action == LucidRuleActionPush) {
                        LucidFrame *pushed = [self pushedFrameForRule:rule];
                        if (pushed && stack.count < 128) [stack addObject:pushed];
                    }
                }
            } else if (rule.action == LucidRuleActionPop) {
                if (stack.count > 0) [stack removeLastObject];
            } else if (rule.action == LucidRuleActionPush) {
                LucidFrame *pushed = [self pushedFrameForRule:rule];
                if (pushed && stack.count < 128) [stack addObject:pushed];
            } else if (rule.action == LucidRuleActionSet) {
                LucidFrame *replacement = [self pushedFrameForRule:rule];
                if (replacement) {
                    if (stack.count > 0) [stack replaceObjectAtIndex:stack.count - 1 withObject:replacement];
                    else [stack addObject:replacement];
                }
            }

            gapCursor = matchEnd;
            pos = matchEnd;
            if (pos <= matchRange.location) pos = matchRange.location + 1;
        }

        // Paint the remainder of the line with the current meta scope.
        NSString *tailMeta = LucidEffectiveMetaScope(stack);
        if (tailMeta && gapCursor < lineLength) {
            LucidPaintLocalRange(paint, cursorLine, tailMeta,
                                 NSMakeRange(gapCursor, lineLength - gapCursor));
        }

        // Line-scoped regions end at EOL unless they have a continuation.
        // Anything pushed inside such a region is discarded with it.
        for (NSUInteger i = 0; i < stack.count; i++) {
            LucidFrame *frame = [stack objectAtIndex:i];
            if (!frame.lineScoped) continue;
            BOOL continues = frame.continuation && contentLength > 0 &&
                [line characterAtIndex:contentLength - 1] == frame.continuationChar;
            if (!continues) {
                [stack removeObjectsInRange:NSMakeRange(i, stack.count - i)];
            }
            break;
        }

        cursorLine = lineEnd;
    }

    return [[LucidState alloc] initWithFrames:stack];
}

@end
