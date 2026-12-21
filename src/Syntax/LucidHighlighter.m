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
