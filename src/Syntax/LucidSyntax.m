//
//  LucidSyntax.m
//  Lucid
//

#import "LucidSyntax.h"

#pragma mark - Helpers

static NSString *LucidTrim(NSString *string) {
    return [string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSArray<NSString *> *LucidCommaList(NSString *string) {
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    for (NSString *part in [string componentsSeparatedByString:@","]) {
        NSString *item = LucidTrim(part);
        if (item.length > 0) [result addObject:item];
    }
    return result;
}

static BOOL LucidBoolValue(NSString *value) {
    NSString *lower = value.lowercaseString;
    return [lower isEqualToString:@"1"] ||
           [lower isEqualToString:@"yes"] ||
           [lower isEqualToString:@"true"] ||
           [lower isEqualToString:@"on"];
}

static unichar LucidDecodeCharacter(NSString *value) {
    if (value.length == 0) return 0;
    NSString *lower = value.lowercaseString;
    if ([lower isEqualToString:@"tab"] || [value isEqualToString:@"\\t"]) return '\t';
    if ([lower isEqualToString:@"space"] || [value isEqualToString:@"\\s"]) return ' ';
    if ([lower isEqualToString:@"newline"] || [value isEqualToString:@"\\n"]) return '\n';
    if ([value isEqualToString:@"\\\\"]) return '\\';
    return [value characterAtIndex:0];
}

static BOOL LucidPatternNeedsFallback(NSString *pattern) {
    NSUInteger length = pattern.length;
    for (NSUInteger i = 0; i < length; i++) {
        if ([pattern characterAtIndex:i] != '\\') continue;
        if (i + 1 >= length) break;
        unichar next = [pattern characterAtIndex:i + 1];

        // Numeric backreferences depend on the absolute group numbering of
        // the original pattern and would address the wrong wrapper group in
        // an alternation.  Give those contexts the deterministic slow path.
        if (next >= '1' && next <= '9') return YES;

        if (next == 'k' && i + 2 < length && [pattern characterAtIndex:i + 2] == '<') return YES;
        if (next == 'G') return YES;
        i++;
    }

    // ICU handles lookaround and named groups, but branch-reset and
    // conditional groups change numbering or are not supported everywhere.
    if ([pattern rangeOfString:@"(?|"].location != NSNotFound) return YES;
    if ([pattern rangeOfString:@"(?("].location != NSNotFound) return YES;
    if ([pattern rangeOfString:@"(?'"].location != NSNotFound) return YES;
    if ([pattern rangeOfString:@"(?P<"].location != NSNotFound) return YES;
    return NO;
}

#pragma mark - LucidRule

@implementation LucidRule
@synthesize regex = _regex;
@synthesize scope = _scope;
@synthesize captures = _captures;
@synthesize action = _action;
@synthesize targetContext = _targetContext;
@synthesize isRegion = _isRegion;
@synthesize metaScope = _metaScope;
@synthesize beginScope = _beginScope;
@synthesize endScope = _endScope;
@synthesize endCaptures = _endCaptures;
@synthesize endRegex = _endRegex;
@synthesize endPattern = _endPattern;
@synthesize endRefGroup = _endRefGroup;
@synthesize escapeChar = _escapeChar;
@synthesize escapeScope = _escapeScope;
@synthesize contentContext = _contentContext;
@synthesize embedScope = _embedScope;
@synthesize lineScoped = _lineScoped;
@synthesize continuation = _continuation;
@synthesize continuationChar = _continuationChar;
@synthesize sourceLine = _sourceLine;
@synthesize embedRefGroup = _embedRefGroup;
@synthesize owner = _owner;
@end

#pragma mark - LucidContext

@interface LucidContext ()
- (void)buildCombinedRegexIfNeeded;
- (void)buildCombinedRegexLocked;
@end

@implementation LucidContext
@synthesize name = _name;
@synthesize rules = _rules;
@synthesize owner = _owner;

- (instancetype)initWithName:(NSString *)name rules:(NSArray<LucidRule *> *)rules {
    self = [super init];
    if (self) {
        _name = [name copy];
        _rules = [rules copy];
    }
    return self;
}

- (NSRegularExpression *)combinedRegex {
    [self buildCombinedRegexIfNeeded];
    return _combinedRegex;
}

- (NSArray<NSNumber *> *)combinedGroupIndexes {
    [self buildCombinedRegexIfNeeded];
    return _combinedGroupIndexes ?: @[];
}

- (void)buildCombinedRegexIfNeeded {
    @synchronized (self) {
        if (_combinedBuilt) return;
        _combinedBuilt = YES;
        if (self.rules.count == 0) return;
        [self buildCombinedRegexLocked];
    }
}

- (void)buildCombinedRegexLocked {

    NSMutableString *pattern = [NSMutableString string];
    NSMutableArray<NSNumber *> *indexes = [NSMutableArray arrayWithCapacity:self.rules.count];
    NSUInteger groupCount = 0;

    for (NSUInteger i = 0; i < self.rules.count; i++) {
        LucidRule *rule = [self.rules objectAtIndex:i];
        NSString *source = rule.regex.pattern;
        if (source.length == 0 || LucidPatternNeedsFallback(source)) return;

        if (pattern.length > 0) [pattern appendString:@"|"];
        [pattern appendFormat:@"(?<r%lu>", (unsigned long)i];
        [pattern appendString:source];
        [pattern appendString:@")"];

        [indexes addObject:@(groupCount + 1)];
        groupCount += 1 + rule.regex.numberOfCaptureGroups;
    }

    NSError *error = nil;
    _combinedRegex = [NSRegularExpression
        regularExpressionWithPattern:pattern
                             options:NSRegularExpressionUseUnixLineSeparators
                               error:&error];
    if (!_combinedRegex) {
        _combinedGroupIndexes = nil;
        return;
    }

    // Guard against a capture-counting mistake: every wrapper must point at a
    // real group and the total must match.
    if (groupCount != _combinedRegex.numberOfCaptureGroups) {
        _combinedRegex = nil;
        _combinedGroupIndexes = nil;
        return;
    }

    _combinedGroupIndexes = [indexes copy];
}

- (NSInteger)ruleIndexForCombinedMatch:(NSTextCheckingResult *)match {
    NSArray<NSNumber *> *indexes = self.combinedGroupIndexes;
    for (NSUInteger i = 0; i < indexes.count; i++) {
        NSUInteger group = [indexes objectAtIndex:i].unsignedIntegerValue;
        if (group < match.numberOfRanges &&
            [match rangeAtIndex:group].location != NSNotFound) {
            return (NSInteger)i;
        }
    }
    return NSNotFound;
}

@end

#pragma mark - Raw model

@interface LucidRawRule : NSObject {
    NSString *_kind;
    NSArray<NSString *> *_fields;
    NSUInteger _line;
}
@property (nonatomic, copy) NSString *kind;
@property (nonatomic, copy) NSArray<NSString *> *fields;
@property (nonatomic, assign) NSUInteger line;
@end

@implementation LucidRawRule
@synthesize kind = _kind;
@synthesize fields = _fields;
@synthesize line = _line;
@end

@interface LucidRawContext : NSObject {
    NSString *_name;
    NSMutableArray<LucidRawRule *> *_items;
}
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) NSMutableArray<LucidRawRule *> *items;
@end

@implementation LucidRawContext
@synthesize name = _name;
@synthesize items = _items;
@end

#pragma mark - Parser

@interface LucidSyntax ()
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy, readwrite) NSString *scope;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *fileExtensions;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *fileNames;
@property (nonatomic, assign, readwrite) NSInteger priority;
@property (nonatomic, copy, readwrite, nullable) NSString *firstLinePattern;
@property (nonatomic, strong, readwrite, nullable) NSRegularExpression *firstLineRegex;
@property (nonatomic, assign, readwrite) BOOL hidden;
@property (nonatomic, copy, readwrite, nullable) NSURL *sourceURL;
@property (nonatomic, strong, readwrite) NSDictionary<NSString *, LucidContext *> *contexts;
@property (nonatomic, strong, readwrite) LucidContext *mainContext;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *warnings;

- (void)addWarning:(NSString *)format, ...;
+ (nullable LucidRawRule *)rawRuleFromLine:(NSString *)line line:(NSUInteger)lineNumber;
- (nullable LucidRule *)compileRule:(LucidRawRule *)raw
                          variables:(NSDictionary<NSString *, NSString *> *)variables;
- (NSArray<LucidRule *> *)resolveContextNamed:(NSString *)name
                                          raw:(NSDictionary<NSString *, LucidRawContext *> *)rawContexts
                                     included:(NSDictionary<NSString *, LucidContext *> *)includedContexts
                                    resolving:(NSMutableSet<NSString *> *)resolving
                                    variables:(NSDictionary<NSString *, NSString *> *)variables;
+ (NSString *)expandPattern:(NSString *)pattern
                  variables:(NSDictionary<NSString *, NSString *> *)variables;
+ (nullable NSDictionary<NSNumber *, NSString *> *)capturesFromValue:(NSString *)value
                                                               line:(NSUInteger)line
                                                              syntax:(LucidSyntax *)syntax;
@end

@implementation LucidSyntax
@synthesize name = _name;
@synthesize scope = _scope;
@synthesize fileExtensions = _fileExtensions;
@synthesize fileNames = _fileNames;
@synthesize priority = _priority;
@synthesize firstLinePattern = _firstLinePattern;
@synthesize firstLineRegex = _firstLineRegex;
@synthesize hidden = _hidden;
@synthesize sourceURL = _sourceURL;
@synthesize contexts = _contexts;
@synthesize mainContext = _mainContext;
@synthesize warnings = _warnings;

+ (nullable instancetype)syntaxWithContentsOfURL:(NSURL *)url {
    return [self syntaxWithContentsOfURL:url visiting:[NSMutableSet set]];
}

+ (nullable instancetype)syntaxWithString:(NSString *)source baseURL:(nullable NSURL *)baseURL {
    return [self syntaxWithSource:source url:baseURL visiting:[NSMutableSet set]];
}

+ (nullable instancetype)syntaxWithContentsOfURL:(NSURL *)url
                                        visiting:(NSMutableSet<NSString *> *)visiting {
    NSString *path = url.standardizedURL.path;
    if (path.length == 0) return nil;
    if ([visiting containsObject:path]) return nil;
    [visiting addObject:path];

    NSError *readError = nil;
    NSString *source = [NSString stringWithContentsOfURL:url
                                                encoding:NSUTF8StringEncoding
                                                   error:&readError];
    if (!source) {
        NSLog(@"LucidSyntax: cannot read %@: %@", path, readError.localizedDescription);
        [visiting removeObject:path];
        return nil;
    }

    LucidSyntax *syntax = [self syntaxWithSource:source url:url visiting:visiting];
    [visiting removeObject:path];
    return syntax;
}

+ (nullable instancetype)syntaxWithSource:(NSString *)source
                                      url:(nullable NSURL *)url
                                 visiting:(NSMutableSet<NSString *> *)visiting {
    LucidSyntax *syntax = [[LucidSyntax alloc] init];
    syntax->_warnings = [NSMutableArray array];
    syntax.sourceURL = url;
    syntax.name = url.lastPathComponent.stringByDeletingPathExtension ?: @"Untitled";
    syntax.scope = @"text.plain";
    syntax.fileExtensions = @[];
    syntax.fileNames = @[];
    syntax.priority = 0;
    syntax.hidden = NO;

    source = [source stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    source = [source stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    if ([source hasPrefix:@"\uFEFF"]) source = [source substringFromIndex:1];

    NSMutableDictionary<NSString *, NSString *> *variables = [NSMutableDictionary dictionary];
    NSMutableArray<NSURL *> *includeURLs = [NSMutableArray array];
    NSMutableDictionary<NSString *, LucidRawContext *> *rawContexts = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *contextOrder = [NSMutableArray array];

    LucidRawContext *currentContext = nil;
    BOOL sawContext = NO;
    NSArray<NSString *> *lines = [source componentsSeparatedByString:@"\n"];

    for (NSUInteger index = 0; index < lines.count; index++) {
        NSUInteger lineNumber = index + 1;
        NSString *trimmed = LucidTrim([lines objectAtIndex:index]);
        if (trimmed.length == 0 || [trimmed hasPrefix:@"#"]) continue;

        BOOL isContextLine = [trimmed isEqualToString:@"context"] ||
            [trimmed hasPrefix:@"context "] ||
            [trimmed hasPrefix:@"context\t"];
        if (isContextLine) {
            NSString *name = LucidTrim([trimmed substringFromIndex:MIN(trimmed.length, (NSUInteger)7)]);
            if (name.length == 0) {
                [syntax addWarning:@"line %lu: empty context name", (unsigned long)lineNumber];
                currentContext = nil;
                continue;
            }
            currentContext = [rawContexts objectForKey:name];
            if (!currentContext) {
                currentContext = [[LucidRawContext alloc] init];
                currentContext.name = name;
                currentContext.items = [NSMutableArray array];
                [rawContexts setObject:currentContext forKey:name];
                [contextOrder addObject:name];
            }
            sawContext = YES;
            continue;
        }

        if ([trimmed hasPrefix:@"variable "] || [trimmed hasPrefix:@"variable\t"]) {
            NSString *rest = LucidTrim([trimmed substringFromIndex:8]);
            NSRange separator = [rest rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]];
            if (separator.location == NSNotFound) {
                [syntax addWarning:@"line %lu: malformed variable", (unsigned long)lineNumber];
                continue;
            }
            NSString *name = [rest substringToIndex:separator.location];
            NSString *value = LucidTrim([rest substringFromIndex:separator.location + 1]);
            if (name.length > 0 && value.length > 0) {
                [variables setObject:value forKey:name];
            } else {
                [syntax addWarning:@"line %lu: malformed variable", (unsigned long)lineNumber];
            }
            continue;
        }

        if (currentContext) {
            LucidRawRule *raw = [self rawRuleFromLine:trimmed line:lineNumber];
            if (raw) {
                [currentContext.items addObject:raw];
            } else {
                [syntax addWarning:@"line %lu: unknown rule", (unsigned long)lineNumber];
            }
            continue;
        }

        NSRange colon = [trimmed rangeOfString:@":"];
        if (colon.location != NSNotFound) {
            NSString *key = LucidTrim([trimmed substringToIndex:colon.location]).lowercaseString;
            NSString *value = LucidTrim([trimmed substringFromIndex:colon.location + 1]);

            if ([key isEqualToString:@"name"]) {
                if (value.length > 0) syntax.name = value;
                continue;
            }
            if ([key isEqualToString:@"scope"]) {
                if (value.length > 0) syntax.scope = value;
                continue;
            }
            if ([key isEqualToString:@"extensions"] || [key isEqualToString:@"extension"]) {
                NSMutableArray<NSString *> *items = [NSMutableArray array];
                for (NSString *item in LucidCommaList(value)) {
                    [items addObject:item.lowercaseString];
                }
                syntax.fileExtensions = items;
                continue;
            }
            if ([key isEqualToString:@"filenames"] || [key isEqualToString:@"filename"]) {
                NSMutableArray<NSString *> *items = [NSMutableArray array];
                for (NSString *item in LucidCommaList(value)) {
                    [items addObject:item.lowercaseString];
                }
                syntax.fileNames = items;
                continue;
            }
            if ([key isEqualToString:@"priority"]) {
                syntax.priority = value.integerValue;
                continue;
            }
            if ([key isEqualToString:@"first_line_match"]) {
                syntax.firstLinePattern = value;
                continue;
            }
            if ([key isEqualToString:@"hidden"]) {
                syntax.hidden = LucidBoolValue(value);
                continue;
            }
            if ([key isEqualToString:@"include"]) {
                if (value.length > 0) {
                    NSURL *includeURL = nil;
                    if ([value hasPrefix:@"/"]) {
                        includeURL = [NSURL fileURLWithPath:value];
                    } else if (url) {
                        includeURL = [url.URLByDeletingLastPathComponent
                                      URLByAppendingPathComponent:value];
                    } else {
                        includeURL = [NSURL fileURLWithPath:value];
                    }
                    [includeURLs addObject:includeURL.standardizedURL];
                }
                continue;
            }

            [syntax addWarning:@"line %lu: unknown metadata '%@'",
             (unsigned long)lineNumber, key];
            continue;
        }

        if (sawContext) {
            [syntax addWarning:@"line %lu: text outside a context", (unsigned long)lineNumber];
        }
    }

    // Load includes and merge their compiled contexts.
    NSMutableDictionary<NSString *, LucidContext *> *includedContexts = [NSMutableDictionary dictionary];
    NSMutableArray<LucidContext *> *includedMains = [NSMutableArray array];
    NSMutableArray<LucidSyntax *> *includedSyntaxes = [NSMutableArray array];
    for (NSURL *includeURL in includeURLs) {
        LucidSyntax *included = [self syntaxWithContentsOfURL:includeURL visiting:visiting];
        if (!included) {
            [syntax addWarning:@"cannot include %@", includeURL.lastPathComponent];
            continue;
        }
        [includedSyntaxes addObject:included];
        [syntax->_warnings addObjectsFromArray:included.warnings];
        for (NSString *name in included.contexts) {
            if (![includedContexts objectForKey:name]) [includedContexts setObject:[included.contexts objectForKey:name] forKey:name];
        }
        if (included.mainContext) [includedMains addObject:included.mainContext];
    }

    // Resolve local contexts, expanding context includes in place.
    NSMutableDictionary<NSString *, LucidContext *> *compiled = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *resolving = [NSMutableSet set];

    for (NSString *name in contextOrder) {
        NSArray<LucidRule *> *rules = [syntax resolveContextNamed:name
                                                              raw:rawContexts
                                                         included:includedContexts
                                                        resolving:resolving
                                                        variables:variables];
        LucidContext *context = [[LucidContext alloc] initWithName:name rules:rules];
        context.owner = syntax;
        [compiled setObject:context forKey:name];
    }

    for (NSString *name in includedContexts) {
        if (![compiled objectForKey:name]) [compiled setObject:[includedContexts objectForKey:name] forKey:name];
    }

    LucidContext *localMain = [compiled objectForKey:@"main"];
    NSMutableArray<LucidRule *> *mainRules = [NSMutableArray array];
    if (localMain) [mainRules addObjectsFromArray:localMain.rules];
    for (LucidContext *includedMain in includedMains) {
        [mainRules addObjectsFromArray:includedMain.rules];
    }
    if (localMain || includedMains.count > 0) {
        LucidContext *main = [[LucidContext alloc] initWithName:@"main" rules:mainRules];
        main.owner = syntax;
        [compiled setObject:main forKey:@"main"];
    } else if (![compiled objectForKey:@"main"]) {
        LucidContext *empty = [[LucidContext alloc] initWithName:@"main" rules:@[]];
        empty.owner = syntax;
        [compiled setObject:empty forKey:@"main"];
    }

    syntax->_includedSyntaxes = [includedSyntaxes copy];
    syntax.contexts = compiled;
    syntax.mainContext = [compiled objectForKey:@"main"];

    if (syntax.firstLinePattern.length > 0) {
        NSString *expanded = [self expandPattern:syntax.firstLinePattern variables:variables];
        syntax.firstLinePattern = expanded;
        NSError *error = nil;
        syntax.firstLineRegex = [NSRegularExpression
            regularExpressionWithPattern:expanded
                                 options:NSRegularExpressionUseUnixLineSeparators
                                   error:&error];
        if (!syntax.firstLineRegex) {
            [syntax addWarning:@"invalid first_line_match: %@", error.localizedDescription];
        }
    }

    syntax.warnings = [syntax->_warnings copy];
    return syntax;
}

+ (nullable LucidRawRule *)rawRuleFromLine:(NSString *)line line:(NSUInteger)lineNumber {
    NSString *trimmed = LucidTrim(line);
    if (trimmed.length == 0) return nil;

    if ([trimmed hasPrefix:@"include "] || [trimmed hasPrefix:@"include\t"]) {
        NSString *target = LucidTrim([trimmed substringFromIndex:7]);
        if (target.length == 0) return nil;
        LucidRawRule *raw = [[LucidRawRule alloc] init];
        raw.kind = @"include";
        raw.fields = @[target];
        raw.line = lineNumber;
        return raw;
    }

    if ([trimmed isEqualToString:@"pop"] || [trimmed hasPrefix:@"pop "] || [trimmed hasPrefix:@"pop\t"]) {
        NSString *pattern = LucidTrim([trimmed substringFromIndex:3]);
        LucidRawRule *raw = [[LucidRawRule alloc] init];
        raw.kind = @"match";
        raw.fields = @[@"match", pattern.length ? pattern : @"(?:)", @"-", @"pop=1"];
        raw.line = lineNumber;
        return raw;
    }

    NSArray<NSString *> *fields = [trimmed componentsSeparatedByString:@"\t"];
    NSString *kind = fields.firstObject;
    if (![kind isEqualToString:@"match"] &&
        ![kind isEqualToString:@"region"] &&
        ![kind isEqualToString:@"pair"] &&
        ![kind isEqualToString:@"rule"]) {
        return nil;
    }

    LucidRawRule *raw = [[LucidRawRule alloc] init];
    raw.kind = kind;
    raw.fields = fields;
    raw.line = lineNumber;
    return raw;
}

+ (NSString *)expandPattern:(NSString *)pattern
                  variables:(NSDictionary<NSString *, NSString *> *)variables {
    if (variables.count == 0 || [pattern rangeOfString:@"{{"].location == NSNotFound) {
        return pattern;
    }

    NSError *error = nil;
    NSRegularExpression *reference = [NSRegularExpression
        regularExpressionWithPattern:@"\\{\\{([A-Za-z_][A-Za-z0-9_.-]*)\\}\\}"
                             options:0
                               error:&error];
    if (!reference) return pattern;

    NSString *current = pattern;
    for (NSUInteger pass = 0; pass < 32; pass++) {
        NSArray<NSTextCheckingResult *> *matches =
            [reference matchesInString:current options:0 range:NSMakeRange(0, current.length)];
        if (matches.count == 0) break;

        NSMutableString *result = [NSMutableString stringWithCapacity:current.length];
        NSUInteger cursor = 0;
        BOOL changed = NO;
        for (NSTextCheckingResult *match in matches) {
            NSRange range = match.range;
            if (range.location < cursor) continue;
            [result appendString:[current substringWithRange:NSMakeRange(cursor, range.location - cursor)]];
            NSRange nameRange = [match rangeAtIndex:1];
            NSString *name = [current substringWithRange:nameRange];
            NSString *value = [variables objectForKey:name];
            if (value) {
                [result appendString:value];
                changed = YES;
            } else {
                [result appendString:[current substringWithRange:range]];
            }
            cursor = NSMaxRange(range);
        }
        if (cursor < current.length) {
            [result appendString:[current substringFromIndex:cursor]];
        }
        current = result;
        if (!changed) break;
    }
    return current;
}

+ (nullable NSDictionary<NSNumber *, NSString *> *)capturesFromValue:(NSString *)value
                                                               line:(NSUInteger)line
                                                              syntax:(LucidSyntax *)syntax {
    if (value.length == 0) return nil;
    NSMutableDictionary<NSNumber *, NSString *> *captures = [NSMutableDictionary dictionary];
    for (NSString *part in [value componentsSeparatedByString:@","]) {
        NSString *item = LucidTrim(part);
        NSRange colon = [item rangeOfString:@":"];
        if (colon.location == NSNotFound) {
            [syntax addWarning:@"line %lu: malformed capture '%@'", (unsigned long)line, item];
            continue;
        }
        NSString *number = LucidTrim([item substringToIndex:colon.location]);
        NSString *scope = LucidTrim([item substringFromIndex:colon.location + 1]);
        if (number.length == 0 || scope.length == 0) continue;
        [captures setObject:scope forKey:@(number.integerValue)];
    }
    return captures.count > 0 ? captures : nil;
}

- (nullable LucidRule *)compileRule:(LucidRawRule *)raw
                          variables:(NSDictionary<NSString *, NSString *> *)variables {
    NSArray<NSString *> *fields = raw.fields;
    NSString *kind = raw.kind;

    NSString *beginPattern = nil;
    NSString *endPattern = nil;
    NSString *scope = nil;
    NSArray<NSString *> *optionFields = @[];

    if ([kind isEqualToString:@"match"] || [kind isEqualToString:@"rule"]) {
        if (fields.count < 3) {
            [self addWarning:@"line %lu: %@ needs a pattern and a scope",
             (unsigned long)raw.line, kind];
            return nil;
        }
        beginPattern = [fields objectAtIndex:1];
        scope = [fields objectAtIndex:2];
        if (fields.count > 3) {
            optionFields = [fields subarrayWithRange:NSMakeRange(3, fields.count - 3)];
        }
    } else if ([kind isEqualToString:@"region"]) {
        if (fields.count < 4) {
            [self addWarning:@"line %lu: region needs begin, end and meta scope",
             (unsigned long)raw.line];
            return nil;
        }
        beginPattern = [fields objectAtIndex:1];
        endPattern = [fields objectAtIndex:2];
        scope = [fields objectAtIndex:3];
        if (fields.count > 4) {
            optionFields = [fields subarrayWithRange:NSMakeRange(4, fields.count - 4)];
        }
    } else if ([kind isEqualToString:@"pair"]) {
        if (fields.count < 4) {
            [self addWarning:@"line %lu: pair needs begin, end and scope",
             (unsigned long)raw.line];
            return nil;
        }
        beginPattern = [fields objectAtIndex:1];
        endPattern = [fields objectAtIndex:2];
        scope = [fields objectAtIndex:3];
        if (fields.count > 4) {
            optionFields = @[[NSString stringWithFormat:@"escape=%@", [fields objectAtIndex:4]]];
        }
    } else {
        return nil;
    }

    NSMutableDictionary<NSString *, NSString *> *options = [NSMutableDictionary dictionary];
    for (NSString *field in optionFields) {
        NSString *item = LucidTrim(field);
        if (item.length == 0) continue;
        NSRange equals = [item rangeOfString:@"="];
        if (equals.location == NSNotFound) {
            [options setObject:@"1" forKey:item.lowercaseString];
            continue;
        }
        NSString *key = LucidTrim([item substringToIndex:equals.location]).lowercaseString;
        NSString *value = LucidTrim([item substringFromIndex:equals.location + 1]);
        key = [key stringByReplacingOccurrencesOfString:@"-" withString:@"_"];
        if (key.length > 0) [options setObject:value forKey:key];
    }

    BOOL isRegion = ![kind isEqualToString:@"match"] && ![kind isEqualToString:@"rule"];

    LucidRule *rule = [[LucidRule alloc] init];
    rule.sourceLine = raw.line;
    rule.owner = self;
    rule.scope = [scope isEqualToString:@"-"] ? nil : scope;

    NSString *expandedBegin = [LucidSyntax expandPattern:beginPattern variables:variables];
    NSError *error = nil;
    rule.regex = [NSRegularExpression regularExpressionWithPattern:expandedBegin
                                                          options:NSRegularExpressionUseUnixLineSeparators
                                                            error:&error];
    if (!rule.regex) {
        [self addWarning:@"line %lu: invalid pattern '%@': %@",
         (unsigned long)raw.line, beginPattern, error.localizedDescription];
        return nil;
    }

    NSString *capturesValue = [options objectForKey:@"captures"];
    if (capturesValue.length > 0) {
        rule.captures = [LucidSyntax capturesFromValue:capturesValue
                                                 line:raw.line
                                                syntax:self];
    }

    if (!isRegion) {
        if (LucidBoolValue([options objectForKey:@"pop"])) {
            rule.action = LucidRuleActionPop;
        } else if ([options objectForKey:@"push"].length > 0) {
            rule.action = LucidRuleActionPush;
            rule.targetContext = [options objectForKey:@"push"];
        } else if ([options objectForKey:@"set"].length > 0) {
            rule.action = LucidRuleActionSet;
            rule.targetContext = [options objectForKey:@"set"];
        }
        return rule;
    }

    rule.isRegion = YES;
    rule.metaScope = [scope isEqualToString:@"-"] ? nil : scope;
    if ([options objectForKey:@"begin"].length > 0 && ![[options objectForKey:@"begin"] isEqualToString:@"-"]) {
        rule.beginScope = [options objectForKey:@"begin"];
    }
    if ([options objectForKey:@"end"].length > 0 && ![[options objectForKey:@"end"] isEqualToString:@"-"]) {
        rule.endScope = [options objectForKey:@"end"];
    }
    if ([options objectForKey:@"meta"].length > 0) {
        rule.metaScope = [[options objectForKey:@"meta"] isEqualToString:@"-"] ? nil : [options objectForKey:@"meta"];
    }

    rule.endPattern = [LucidSyntax expandPattern:endPattern variables:variables];
    rule.endRefGroup = [options objectForKey:@"end_ref"].integerValue;
    if ([options objectForKey:@"line"].length > 0) {
        rule.lineScoped = LucidBoolValue([options objectForKey:@"line"]);
    }
    if ([rule.endPattern isEqualToString:@"$"] || [rule.endPattern isEqualToString:@"\\n"]) {
        rule.lineScoped = YES;
    }

    if (![rule.endPattern isEqualToString:@"$"] && rule.endPattern.length > 0) {
        NSString *endForCompile = rule.endPattern;
        if (rule.endRefGroup > 0) {
            // The dynamic part is compiled per region instance.  Compile a
            // conservative placeholder so that the rule still has a regex.
            endForCompile = [endForCompile stringByReplacingOccurrencesOfString:@"\\1"
                                                                     withString:@"(?:.*?)"];
        }
        rule.endRegex = [NSRegularExpression regularExpressionWithPattern:endForCompile
                                                                 options:NSRegularExpressionUseUnixLineSeparators
                                                                   error:&error];
        if (!rule.endRegex) {
            [self addWarning:@"line %lu: invalid end pattern '%@': %@",
             (unsigned long)raw.line, endPattern, error.localizedDescription];
            return nil;
        }
    }

    NSString *endCapturesValue = [options objectForKey:@"end_captures"];
    if (endCapturesValue.length > 0) {
        rule.endCaptures = [LucidSyntax capturesFromValue:endCapturesValue
                                                    line:raw.line
                                                   syntax:self];
    }

    if ([options objectForKey:@"escape"].length > 0) {
        rule.escapeChar = LucidDecodeCharacter([options objectForKey:@"escape"]);
    }
    if ([options objectForKey:@"escape_scope"].length > 0) {
        rule.escapeScope = [options objectForKey:@"escape_scope"];
    }
    if ([options objectForKey:@"content"].length > 0) {
        rule.contentContext = [options objectForKey:@"content"];
    }
    if ([options objectForKey:@"embed"].length > 0) {
        rule.embedScope = [options objectForKey:@"embed"];
    }
    if ([options objectForKey:@"embed_ref"].length > 0) {
        rule.embedRefGroup = [options objectForKey:@"embed_ref"].integerValue;
    }
    if ([options objectForKey:@"push"].length > 0) {
        rule.action = LucidRuleActionPush;
        rule.targetContext = [options objectForKey:@"push"];
    }
    if ([options objectForKey:@"continuation"].length > 0) {
        NSString *value = [options objectForKey:@"continuation"];
        NSString *lower = value.lowercaseString;
        if ([lower isEqualToString:@"0"] || [lower isEqualToString:@"no"] ||
            [lower isEqualToString:@"false"] || [lower isEqualToString:@"off"]) {
            rule.continuation = NO;
        } else {
            rule.continuation = YES;
            rule.continuationChar = LucidBoolValue(value) ? '\\' : LucidDecodeCharacter(value);
            if (rule.continuationChar == 0) rule.continuationChar = '\\';
        }
    }

    return rule;
}

- (NSArray<LucidRule *> *)resolveContextNamed:(NSString *)name
                                          raw:(NSDictionary<NSString *, LucidRawContext *> *)rawContexts
                                     included:(NSDictionary<NSString *, LucidContext *> *)includedContexts
                                    resolving:(NSMutableSet<NSString *> *)resolving
                                    variables:(NSDictionary<NSString *, NSString *> *)variables {
    LucidRawContext *raw = [rawContexts objectForKey:name];
    if (!raw) {
        LucidContext *included = [includedContexts objectForKey:name];
        return included ? included.rules : @[];
    }
    if ([resolving containsObject:name]) {
        [self addWarning:@"context include cycle at '%@'", name];
        return @[];
    }
    [resolving addObject:name];

    NSMutableArray<LucidRule *> *rules = [NSMutableArray array];
    for (LucidRawRule *item in raw.items) {
        if ([item.kind isEqualToString:@"include"]) {
            NSString *target = item.fields.firstObject;
            if (target.length > 0) {
                [rules addObjectsFromArray:[self resolveContextNamed:target
                                                                 raw:rawContexts
                                                            included:includedContexts
                                                           resolving:resolving
                                                           variables:variables]];
            }
            continue;
        }
        LucidRule *rule = [self compileRule:item variables:variables];
        if (rule) [rules addObject:rule];
    }

    [resolving removeObject:name];
    return rules;
}

- (void)addWarning:(NSString *)format, ... {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    if (!_warnings) _warnings = [NSMutableArray array];
    [_warnings addObject:message];
}

- (nullable LucidContext *)contextNamed:(NSString *)name {
    return [self.contexts objectForKey:name];
}

@end
