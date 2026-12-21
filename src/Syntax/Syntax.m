//
//  Syntax.m
//  Lucid
//
//  AppKit-facing syntax registry, theme and text-storage bridge.
//

#import "Syntax.h"
#import "LucidHighlighter.h"

@interface LucidSyntaxScopeResolver : NSObject <LucidSyntaxResolving>
+ (instancetype)shared;
@end

@implementation LucidSyntaxScopeResolver

+ (instancetype)shared {
    static LucidSyntaxScopeResolver *resolver;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        resolver = [[LucidSyntaxScopeResolver alloc] init];
    });
    return resolver;
}

- (nullable LucidSyntax *)syntaxForScope:(NSString *)scope {
    return [Syntax syntaxForScope:scope];
}

@end

@implementation Syntax

#pragma mark - Registry

+ (NSArray<NSURL *> *)syntaxDirectories {
    NSMutableArray<NSURL *> *directories = [NSMutableArray array];

    NSBundle *bundle = [NSBundle mainBundle];
    NSURL *resourceURL = bundle.resourceURL;
    if (resourceURL) {
        [directories addObject:[resourceURL URLByAppendingPathComponent:@"Syntaxes"]];
    }
    NSURL *named = [bundle URLForResource:@"Syntaxes" withExtension:nil];
    if (named) [directories addObject:named];

    NSURL *executable = bundle.executableURL;
    if (executable) {
        NSURL *macOS = [executable URLByDeletingLastPathComponent];
        NSURL *contents = [macOS URLByDeletingLastPathComponent];
        [directories addObject:[contents URLByAppendingPathComponent:@"Resources/Syntaxes"]];
    }

    NSString *cwd = [NSFileManager defaultManager].currentDirectoryPath;
    if (cwd.length > 0) {
        NSURL *cwdURL = [NSURL fileURLWithPath:cwd isDirectory:YES];
        [directories addObject:[cwdURL URLByAppendingPathComponent:@"Resources/Syntaxes"]];
        // Legacy layout kept for checkouts made before the Resources move.
        [directories addObject:[cwdURL URLByAppendingPathComponent:@"Resource/Syntaxes"]];
    }

    NSMutableArray<NSURL *> *unique = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSFileManager *manager = [NSFileManager defaultManager];
    for (NSURL *directory in directories) {
        NSString *path = directory.standardizedURL.path;
        if (path.length == 0 || [seen containsObject:path]) continue;
        [seen addObject:path];
        BOOL isDirectory = NO;
        if ([manager fileExistsAtPath:path isDirectory:&isDirectory] && isDirectory) {
            [unique addObject:directory.standardizedURL];
        }
    }
    return unique;
}

+ (NSDictionary<NSString *, id> *)registry {
    static NSDictionary<NSString *, id> *registry;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary<NSString *, LucidSyntax *> *byScope = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, LucidSyntax *> *byExtension = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, LucidSyntax *> *byName = [NSMutableDictionary dictionary];

        NSFileManager *manager = [NSFileManager defaultManager];
        NSMutableArray<NSURL *> *files = [NSMutableArray array];
        for (NSURL *directory in [self syntaxDirectories]) {
            NSDirectoryEnumerator<NSURL *> *enumerator =
                [manager enumeratorAtURL:directory
              includingPropertiesForKeys:nil
                                 options:NSDirectoryEnumerationSkipsHiddenFiles
                            errorHandler:nil];
            for (NSURL *file in enumerator) {
                if ([file.pathExtension.lowercaseString isEqualToString:@"lucid-syntax"]) {
                    [files addObject:file];
                }
            }
        }

        // Deterministic order: base syntaxes (C) load before overlays (C++,
        // Objective-C) so that includes and scope collisions stay predictable.
        [files sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
            return [a.lastPathComponent.lowercaseString
                compare:b.lastPathComponent.lowercaseString];
        }];

        for (NSURL *file in files) {
            LucidSyntax *syntax = [LucidSyntax syntaxWithContentsOfURL:file];
            if (!syntax) continue;
            for (NSString *warning in syntax.warnings) {
                NSLog(@"LucidSyntax[%@]: %@", file.lastPathComponent, warning);
            }
            if (syntax.scope.length == 0 || [byScope objectForKey:syntax.scope]) continue;
            [byScope setObject:syntax forKey:syntax.scope];

            for (NSString *extension in syntax.fileExtensions) {
                LucidSyntax *existing = [byExtension objectForKey:extension];
                if (!existing || syntax.priority > existing.priority) {
                    [byExtension setObject:syntax forKey:extension];
                }
            }
            for (NSString *name in syntax.fileNames) {
                if (![byName objectForKey:name]) [byName setObject:syntax forKey:name];
            }
        }

        // Objective-C owns .h/.m and Objective-C++ owns .mm; C and C++ keep
        // their unambiguous extensions.  This mirrors Xcode's defaults.
        LucidSyntax *objc = [byScope objectForKey:@"source.objc"];
        if (objc) {
            [byExtension setObject:objc forKey:@"h"];
            [byExtension setObject:objc forKey:@"m"];
        }
        LucidSyntax *objcpp = [byScope objectForKey:@"source.objc++"];
        if (objcpp) [byExtension setObject:objcpp forKey:@"mm"];

        registry = @{
            @"byScope": byScope,
            @"byExtension": byExtension,
            @"byName": byName,
        };
        NSLog(@"Lucid: loaded %lu syntax definitions", (unsigned long)byScope.count);
    });
    return registry;
}

+ (nullable LucidSyntax *)syntaxForFileName:(NSString *)fileName {
    NSDictionary<NSString *, id> *registry = [self registry];
    NSDictionary<NSString *, LucidSyntax *> *byName = registry[@"byName"];
    NSDictionary<NSString *, LucidSyntax *> *byExtension = registry[@"byExtension"];

    NSString *base = fileName.lastPathComponent.lowercaseString;
    if (base.length == 0) base = @"untitled.m";

    LucidSyntax *syntax = byName[base];
    if (syntax) return syntax;

    NSString *extension = base.pathExtension;
    if (extension.length > 0) {
        syntax = byExtension[extension];
        if (syntax) return syntax;
    }
    return nil;
}

+ (nullable LucidSyntax *)syntaxForScope:(NSString *)scope {
    if (scope.length == 0) return nil;
    NSDictionary<NSString *, id> *registry = [self registry];
    NSDictionary<NSString *, LucidSyntax *> *byScope = registry[@"byScope"];
    return byScope[scope];
}

#pragma mark - Theme

+ (NSColor *)colorWithHex:(uint32_t)hex {
    return [NSColor colorWithSRGBRed:((hex >> 16) & 0xFF) / 255.0
                               green:((hex >> 8) & 0xFF) / 255.0
                                blue:(hex & 0xFF) / 255.0
                               alpha:1.0];
}

+ (NSDictionary<NSString *, NSColor *> *)theme {
    static NSDictionary<NSString *, NSColor *> *theme;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        theme = @{
            @"comment":                         [self colorWithHex:0x6B7480],
            @"comment.line":                    [self colorWithHex:0x6B7480],
            @"comment.block":                   [self colorWithHex:0x6B7480],
            @"comment.block.documentation":     [self colorWithHex:0x7F8A96],

            @"string":                          [self colorWithHex:0x98C379],
            @"string.quoted":                   [self colorWithHex:0x98C379],
            @"string.regexp":                   [self colorWithHex:0x56B6C2],
            @"string.other":                    [self colorWithHex:0x98C379],

            @"constant":                        [self colorWithHex:0xD19A66],
            @"constant.numeric":                [self colorWithHex:0xD19A66],
            @"constant.language":               [self colorWithHex:0xD19A66],
            @"constant.character":              [self colorWithHex:0xD19A66],
            @"constant.character.escape":       [self colorWithHex:0xE5C07B],
            @"constant.other":                  [self colorWithHex:0xD19A66],
            @"constant.other.placeholder":      [self colorWithHex:0xE5C07B],

            @"keyword":                         [self colorWithHex:0xC678DD],
            @"keyword.control":                 [self colorWithHex:0xC678DD],
            @"keyword.control.import":          [self colorWithHex:0xC678DD],
            @"keyword.operator":                [self colorWithHex:0x56B6C2],
            @"keyword.operator.word":           [self colorWithHex:0xC678DD],
            @"keyword.other":                   [self colorWithHex:0xC678DD],

            @"storage":                         [self colorWithHex:0xC678DD],
            @"storage.type":                    [self colorWithHex:0x56B6C2],
            @"storage.modifier":                [self colorWithHex:0xC678DD],

            @"support":                         [self colorWithHex:0x61AFEF],
            @"support.function":                [self colorWithHex:0x61AFEF],
            @"support.class":                   [self colorWithHex:0xE5C07B],
            @"support.type":                    [self colorWithHex:0x56B6C2],
            @"support.constant":                [self colorWithHex:0xD19A66],
            @"support.variable":                [self colorWithHex:0xE06C75],
            @"support.namespace":               [self colorWithHex:0xE5C07B],

            @"entity":                          [self colorWithHex:0xE5C07B],
            @"entity.name":                     [self colorWithHex:0xE5C07B],
            @"entity.name.type":                [self colorWithHex:0xE5C07B],
            @"entity.name.class":               [self colorWithHex:0xE5C07B],
            @"entity.name.function":            [self colorWithHex:0x61AFEF],
            @"entity.name.tag":                 [self colorWithHex:0xE06C75],
            @"entity.name.section":             [self colorWithHex:0x61AFEF],
            @"entity.other.inherited-class":    [self colorWithHex:0xE5C07B],

            @"variable":                        [self colorWithHex:0xE06C75],
            @"variable.parameter":              [self colorWithHex:0xD19A66],
            @"variable.language":               [self colorWithHex:0xE06C75],
            @"variable.function":               [self colorWithHex:0x61AFEF],
            @"variable.other":                  [self colorWithHex:0xE06C75],

            @"punctuation":                     [self colorWithHex:0xABB2BF],
            @"punctuation.definition":          [self colorWithHex:0xABB2BF],
            @"punctuation.separator":           [self colorWithHex:0xABB2BF],
            @"punctuation.terminator":          [self colorWithHex:0xABB2BF],

            @"markup.heading":                  [self colorWithHex:0x61AFEF],
            @"markup.bold":                     [self colorWithHex:0xE5C07B],
            @"markup.italic":                   [self colorWithHex:0xC678DD],
            @"markup.raw":                      [self colorWithHex:0x98C379],
            @"markup.list":                     [self colorWithHex:0xE06C75],
            @"markup.quote":                    [self colorWithHex:0x6B7480],
            @"markup.link":                     [self colorWithHex:0x56B6C2],
            @"markup.underline":                [self colorWithHex:0x56B6C2],
            @"markup.inserted":                 [self colorWithHex:0x98C379],
            @"markup.deleted":                  [self colorWithHex:0xE06C75],

            @"preprocessor":                    [self colorWithHex:0xC678DD],
            @"annotation":                      [self colorWithHex:0xE5C07B],

            @"invalid":                         [self colorWithHex:0xE06C75],
            @"invalid.illegal":                 [self colorWithHex:0xE06C75],
            @"invalid.deprecated":              [self colorWithHex:0xE5C07B],
        };
    });
    return theme;
}

+ (NSColor *)colorForScope:(NSString *)scope {
    if (scope.length == 0) return nil;

    static NSMutableDictionary<NSString *, id> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSMutableDictionary dictionary];
    });

    id cached = nil;
    @synchronized (cache) {
        cached = cache[scope];
    }
    if (cached) return (cached == [NSNull null]) ? nil : cached;

    NSDictionary<NSString *, NSColor *> *theme = [self theme];
    NSColor *best = nil;
    NSUInteger bestLength = 0;

    NSArray<NSString *> *parts = [scope componentsSeparatedByString:@"."];
    NSMutableString *prefix = [NSMutableString string];
    for (NSString *part in parts) {
        if (prefix.length > 0) [prefix appendString:@"."];
        [prefix appendString:part];
        NSColor *color = theme[prefix];
        if (color && prefix.length > bestLength) {
            best = color;
            bestLength = prefix.length;
        }
    }

    @synchronized (cache) {
        cache[scope] = best ?: [NSNull null];
    }
    return best;
}

+ (NSColor *)defaultColor {
    return [self colorWithHex:0xD7DAE0];
}

+ (NSColor *)backgroundColor {
    return [self colorWithHex:0x16181D];
}

#pragma mark - Highlighting

+ (void)highlightString:(NSString *)text
               fileName:(NSString *)fileName
                  paint:(SyntaxScopePaintBlock)paint {
    if (text.length == 0 || !paint) return;

    LucidSyntax *syntax = [self syntaxForFileName:fileName];
    if (!syntax) return;

    LucidHighlighter *highlighter = [[LucidHighlighter alloc] initWithSyntax:syntax];
    highlighter.syntaxResolver = [LucidSyntaxScopeResolver shared];
    [highlighter highlightString:text
                           range:NSMakeRange(0, text.length)
                           state:[highlighter initialState]
                           paint:paint];
}

+ (nullable LucidIncrementalHighlighter *)incrementalHighlighterForFileName:(NSString *)fileName {
    LucidSyntax *syntax = [self syntaxForFileName:fileName];
    if (!syntax) return nil;
    return [[LucidIncrementalHighlighter alloc]
        initWithSyntax:syntax
        syntaxResolver:[LucidSyntaxScopeResolver shared]];
}

+ (void)highlight:(NSTextStorage *)storage fileName:(NSString *)fileName {
    [self highlight:storage
           fileName:fileName
              range:NSMakeRange(0, storage.length)];
}

+ (void)highlight:(NSTextStorage *)storage
         fileName:(NSString *)fileName
            range:(NSRange)range {
    if (!storage) return;
    NSUInteger length = storage.length;
    if (length == 0) return;

    if (range.location > length) return;
    if (range.length > length - range.location) {
        range = NSMakeRange(range.location, length - range.location);
    }
    if (range.length == 0) return;

    [storage beginEditing];
    [storage removeAttribute:NSForegroundColorAttributeName range:range];
    [storage addAttribute:NSForegroundColorAttributeName
                    value:[self defaultColor]
                    range:range];

    LucidSyntax *syntax = [self syntaxForFileName:fileName];
    if (syntax) {
        LucidHighlighter *highlighter = [[LucidHighlighter alloc] initWithSyntax:syntax];
        highlighter.syntaxResolver = [LucidSyntaxScopeResolver shared];

        [highlighter highlightString:storage.string
                               range:range
                               state:[highlighter initialState]
                               paint:^(NSString *scope, NSRange paintRange) {
            NSColor *color = [Syntax colorForScope:scope];
            if (!color) return;
            if (paintRange.location > length) return;
            if (paintRange.length > length - paintRange.location) {
                paintRange.length = length - paintRange.location;
            }
            if (paintRange.length == 0) return;
            [storage addAttribute:NSForegroundColorAttributeName
                            value:color
                            range:paintRange];
        }];
    }

    [storage endEditing];
}

@end
