//
//  SyntaxTests.m
//  Lucid
//
//  Foundation-only tests for the .lucid-syntax parser and highlighting engine.
//  Run from the repository root or pass the Resources/Syntaxes directory.
//

#import <Foundation/Foundation.h>
#import "LucidSyntax.h"
#import "LucidHighlighter.h"

#if defined(LUCID_NO_POOL)
#include <unistd.h>
#endif

static int gFailures = 0;
static int gChecks = 0;

static void LucidExpect(BOOL condition, NSString *format, ...) {
    gChecks++;
    if (condition) return;
    gFailures++;
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    fprintf(stderr, "FAIL: %s\n", message.UTF8String);
}

static NSString *LucidTestSyntaxDirectory(int argc, const char *argv[]) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (argc > 1) [candidates addObject:[NSString stringWithUTF8String:argv[1]]];
    [candidates addObject:@"Resources/Syntaxes"];
    [candidates addObject:@"../Resources/Syntaxes"];

    NSString *executable = [[NSProcessInfo processInfo] arguments].firstObject;
    if (executable.length > 0) {
        NSURL *dir = [NSURL fileURLWithPath:executable].URLByDeletingLastPathComponent;
        [candidates addObject:[[dir URLByAppendingPathComponent:@"../Resources/Syntaxes"] path]];
        [candidates addObject:[[dir URLByAppendingPathComponent:@"Resources/Syntaxes"] path]];
    }
    for (NSString *candidate in candidates) {
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:candidate isDirectory:&isDir] && isDir) {
            return candidate.stringByStandardizingPath;
        }
    }
    return nil;
}

@interface LucidTestRegistry : NSObject <LucidSyntaxResolving> {
    NSString *_directory;
    NSDictionary<NSString *, LucidSyntax *> *_byScope;
    NSDictionary<NSString *, LucidSyntax *> *_byFile;
}
@property (nonatomic, copy) NSString *directory;
@property (nonatomic, strong) NSDictionary<NSString *, LucidSyntax *> *byScope;
@property (nonatomic, strong) NSDictionary<NSString *, LucidSyntax *> *byFile;
- (instancetype)initWithDirectory:(NSString *)directory;
- (nullable LucidSyntax *)syntaxForScope:(NSString *)scope;
- (nullable LucidSyntax *)syntaxNamed:(NSString *)fileName;
@end

@implementation LucidTestRegistry
@synthesize directory = _directory;
@synthesize byScope = _byScope;
@synthesize byFile = _byFile;

- (instancetype)initWithDirectory:(NSString *)directory {
    self = [super init];
    if (self) {
        self.directory = directory;
        NSMutableDictionary<NSString *, LucidSyntax *> *byScope = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, LucidSyntax *> *byFile = [NSMutableDictionary dictionary];
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray<NSString *> *files = [[fm contentsOfDirectoryAtPath:directory error:NULL]
            sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *name in files) {
            if (![name.pathExtension isEqualToString:@"lucid-syntax"]) continue;
            NSURL *url = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:name]];
            LucidSyntax *syntax = [LucidSyntax syntaxWithContentsOfURL:url];
            if (!syntax) continue;
            if (syntax.scope.length > 0) [byScope setObject:syntax forKey:syntax.scope];
            [byFile setObject:syntax forKey:name];
        }
        self.byScope = byScope;
        self.byFile = byFile;
    }
    return self;
}

- (nullable LucidSyntax *)syntaxForScope:(NSString *)scope {
    return [self.byScope objectForKey:scope];
}

- (nullable LucidSyntax *)syntaxNamed:(NSString *)fileName {
    return [self.byFile objectForKey:fileName];
}

@end

static NSArray<NSString *> *LucidHighlight(LucidSyntax *syntax,
                                           NSString *text,
                                           LucidTestRegistry *registry) {
    NSMutableArray<NSString *> *scopes = [NSMutableArray arrayWithCapacity:text.length];
    for (NSUInteger i = 0; i < text.length; i++) [scopes addObject:@""];

    LucidHighlighter *highlighter = [[LucidHighlighter alloc] initWithSyntax:syntax];
    if (registry) highlighter.syntaxResolver = registry;
    [highlighter highlightString:text
                           range:NSMakeRange(0, text.length)
                           state:[highlighter initialState]
                           paint:^(NSString *scope, NSRange range) {
        if (!scope) return;
        NSUInteger end = MIN(NSMaxRange(range), scopes.count);
        for (NSUInteger i = range.location; i < end; i++) {
            [scopes replaceObjectAtIndex:i withObject:scope];
        }
    }];
    return scopes;
}

static NSString *LucidIncrementalScopeAt(LucidHighlightBatch *batch, NSUInteger location) {
    NSUInteger count = batch.spanData.length / sizeof(LucidHighlightSpan);
    const LucidHighlightSpan *spans = batch.spanData.bytes;
    for (NSUInteger index = 0; index < count; index++) {
        if (NSLocationInRange(location, spans[index].range) &&
            spans[index].scope < batch.scopes.count) {
            return batch.scopes[spans[index].scope];
        }
    }
    return nil;
}

static void LucidExpectScope(NSString *text,
                             NSArray<NSString *> *scopes,
                             NSString *substring,
                             NSString *expectedPrefix,
                             NSString *label) {
    NSRange range = [text rangeOfString:substring];
    if (range.location == NSNotFound) {
        LucidExpect(NO, @"%@: substring '%@' not found", label, substring);
        return;
    }
    NSString *actual = [scopes objectAtIndex:range.location];
    BOOL ok = [actual isEqualToString:expectedPrefix] ||
              [actual hasPrefix:[expectedPrefix stringByAppendingString:@"."]];
    LucidExpect(ok, @"%@: '%@' at %lu has scope '%@', expected prefix '%@'",
                label, substring, (unsigned long)range.location, actual, expectedPrefix);
}

static void LucidExpectScopeAt(NSString *text,
                               NSArray<NSString *> *scopes,
                               NSUInteger index,
                               NSString *expectedPrefix,
                               NSString *label) {
    if (index >= scopes.count) {
        LucidExpect(NO, @"%@: index %lu out of bounds", label, (unsigned long)index);
        return;
    }
    NSString *actual = [scopes objectAtIndex:index];
    BOOL ok = [actual isEqualToString:expectedPrefix] ||
              [actual hasPrefix:[expectedPrefix stringByAppendingString:@"."]];
    LucidExpect(ok, @"%@: '%@' at %lu has scope '%@', expected prefix '%@'",
                label, [text substringWithRange:NSMakeRange(index, 1)],
                (unsigned long)index, actual, expectedPrefix);
}

static void TestParserAndInlineSyntax(void) {
    NSString *source =
        @"name: Test Lang\n"
         "scope: source.test\n"
         "extensions: tst, test\n"
         "filenames: Testfile\n"
         "priority: 7\n"
         "first_line_match: ^#!.*test\n"
         "variable ident [a-z][a-z0-9]*\n"
         "context main\n"
         "rule\t\\bif\\b\tkeyword.control.test\tcaptures=1:keyword.control.test\n"
         "include shared\n"
         "context shared\n"
         "region\t\"\t\"\tstring.quoted.double.test\tescape=\\\n"
         "rule\t{{ident}}\tvariable.other.test\n";

    LucidSyntax *syntax = [LucidSyntax syntaxWithString:source baseURL:nil];
    LucidExpect(syntax != nil, @"inline syntax should parse");
    LucidExpect([syntax.name isEqualToString:@"Test Lang"], @"name metadata");
    LucidExpect([syntax.scope isEqualToString:@"source.test"], @"scope metadata");
    LucidExpect([syntax.fileExtensions isEqualToArray:(@[@"tst", @"test"])], @"extensions metadata");
    LucidExpect([syntax.fileNames isEqualToArray:(@[@"testfile"])], @"filenames metadata");
    LucidExpect(syntax.priority == 7, @"priority metadata");
    LucidExpect(syntax.warnings.count == 0, @"inline syntax has no warnings: %@", syntax.warnings);
    LucidExpect(syntax.firstLineRegex != nil, @"first_line_match compiles");
    LucidExpect([LucidHighlighter syntax:syntax matchesFirstLine:@"#!/bin/test"],
                @"first_line_match matches");
    LucidExpect(![LucidHighlighter syntax:syntax matchesFirstLine:@"plain text"],
                @"first_line_match rejects");

    NSString *text = @"if \"abc\\\"d\" foo\n";
    NSArray<NSString *> *scopes = LucidHighlight(syntax, text, nil);
    LucidExpectScope(text, scopes, @"if", @"keyword.control.test", @"inline keyword");
    LucidExpectScope(text, scopes, @"abc", @"string.quoted.double.test", @"inline string");
    LucidExpectScope(text, scopes, @"\\\"", @"constant.character.escape", @"inline escape");
    LucidExpectScope(text, scopes, @"foo", @"variable.other.test", @"variable expansion");

    // A context include cycle must warn and terminate.
    NSString *cycle = @"name: Cycle\n"
                       "scope: source.cycle\n"
                       "context a\n"
                       "include b\n"
                       "context b\n"
                       "include a\n";
    LucidSyntax *cycleSyntax = [LucidSyntax syntaxWithString:cycle baseURL:nil];
    LucidExpect(cycleSyntax != nil, @"cyclic syntax still loads");
    LucidExpect(cycleSyntax.warnings.count > 0, @"cyclic include produces a warning");
}

static void TestC(void) {
    LucidTestRegistry *registry = nil;
    NSString *dir = LucidTestSyntaxDirectory(0, NULL);
    registry = [[LucidTestRegistry alloc] initWithDirectory:dir];
    LucidSyntax *syntax = [registry syntaxNamed:@"C.lucid-syntax"];
    LucidExpect(syntax != nil, @"C syntax loads");
    LucidExpect(syntax.warnings.count == 0, @"C syntax has no warnings: %@", syntax.warnings);

    NSString *code = @"int main(void) { return 0; }\n";
    NSArray<NSString *> *scopes = LucidHighlight(syntax, code, registry);
    LucidExpectScope(code, scopes, @"int", @"storage.type.c", @"C int type");
    LucidExpectScopeAt(code, scopes, [code rangeOfString:@"return"].location,
                       @"keyword.control.c", @"C keyword at offset");
    LucidExpectScope(code, scopes, @"main", @"variable.function.c", @"C function name");
    LucidExpectScope(code, scopes, @"return", @"keyword.control.c", @"C return keyword");
    LucidExpectScope(code, scopes, @"0", @"constant.numeric.c", @"C number");

    NSString *comment = @"/* hello\nworld */ int x;\n";
    scopes = LucidHighlight(syntax, comment, registry);
    LucidExpectScope(comment, scopes, @"hello", @"comment.block.c", @"block comment first line");
    LucidExpectScope(comment, scopes, @"world", @"comment.block.c", @"block comment continuation");
    LucidExpectScope(comment, scopes, @"/*", @"punctuation.definition.comment.begin.c", @"comment begin");
    LucidExpectScope(comment, scopes, @"*/", @"punctuation.definition.comment.end.c", @"comment end");
    LucidExpectScope(comment, scopes, @"int", @"storage.type.c", @"code after comment");

    NSString *stringCode = @"char *s = \"xy\\\"zw\";\nint x;\n";
    scopes = LucidHighlight(syntax, stringCode, registry);
    LucidExpectScope(stringCode, scopes, @"xy", @"string.quoted.double.c", @"string content");
    LucidExpectScope(stringCode, scopes, @"\\\"", @"constant.character.escape.c", @"string escape");
    LucidExpectScope(stringCode, scopes, @"zw", @"string.quoted.double.c", @"string after escape");
    LucidExpectScope(stringCode, scopes, @"int", @"storage.type.c", @"code after string");

    NSString *preprocessor = @"#include <stdio.h>\n#define MAX(a, b) ((a) > (b) ? (a) : (b))\n";
    scopes = LucidHighlight(syntax, preprocessor, registry);
    LucidExpectScope(preprocessor, scopes, @"#include", @"keyword.control.import.c", @"include directive");
    LucidExpectScope(preprocessor, scopes, @"<stdio.h>", @"string.quoted.include.c", @"include path");
    LucidExpectScope(preprocessor, scopes, @"MAX", @"entity.name.function.c", @"macro name");

    NSString *call = @"printf(\"x %d\", 1);\n";
    scopes = LucidHighlight(syntax, call, registry);
    LucidExpectScope(call, scopes, @"printf", @"variable.function.c", @"C call");

    // Line-by-line highlighting must carry the open block comment state.
    LucidHighlighter *highlighter = [[LucidHighlighter alloc] initWithSyntax:syntax];
    LucidState *initial = [highlighter initialState];
    NSString *first = @"/* open\n";
    LucidState *state = [highlighter highlightString:first
                                              range:NSMakeRange(0, first.length)
                                              state:initial
                                              paint:nil];
    LucidExpect(![state isEquivalentToState:initial], @"open comment changes state");
    NSString *second = @"still comment */ int y;\n";
    NSMutableArray<NSString *> *secondScopes = [NSMutableArray array];
    for (NSUInteger i = 0; i < second.length; i++) [secondScopes addObject:@""];
    [highlighter highlightString:second
                           range:NSMakeRange(0, second.length)
                           state:state
                           paint:^(NSString *scope, NSRange range) {
        if (!scope) return;
        for (NSUInteger i = range.location; i < MIN(NSMaxRange(range), secondScopes.count); i++) {
            [secondScopes replaceObjectAtIndex:i withObject:scope];
        }
    }];
    LucidExpectScope(second, secondScopes, @"still", @"comment.block.c", @"continued comment");
    LucidExpectScope(second, secondScopes, @"int", @"storage.type.c", @"code after continued comment");
}

static void TestIncrementalHighlightCache(LucidTestRegistry *registry) {
    LucidSyntax *syntax = [registry syntaxNamed:@"C.lucid-syntax"];
    LucidIncrementalHighlighter *cache = [[LucidIncrementalHighlighter alloc]
        initWithSyntax:syntax
        syntaxResolver:registry];
    NSString *text = @"int before;\n"
                      "/* opening\n"
                      "inside\n"
                      "*/\n"
                      "int after;\n"
                      "int tail;\n";
    NSError *error = nil;
    LucidHighlightBatch *batch = [cache updateText:text
                                       editedRange:NSMakeRange(NSNotFound, 0)
                                    changeInLength:0
                                      shouldCancel:nil
                                             error:&error];
    LucidExpect(batch != nil && error == nil, @"initial incremental cache builds: %@", error);
    LucidExpect(batch.scannedLineCount == 6, @"initial cache scans all six lines");
    NSRange inside = [text rangeOfString:@"inside"];
    NSString *insideScope = LucidIncrementalScopeAt(batch, inside.location);
    LucidExpect([insideScope hasPrefix:@"comment.block"],
                @"initial cache highlights multiline comment, got %@", insideScope);

    LucidHighlightBatch *visibleBatch = [cache highlightVisibleText:text
                                                    visibleRange:inside
                                                      shouldCancel:nil
                                                              error:&error];
    LucidExpect(visibleBatch != nil && visibleBatch.scannedLineCount == 3,
                @"visible highlighting scans only the prefix needed for lexer state");
    LucidExpect([LucidIncrementalScopeAt(visibleBatch, inside.location) hasPrefix:@"comment.block"],
                @"visible-range pass carries multiline comment state");
    LucidExpect(LucidIncrementalScopeAt(visibleBatch, [text rangeOfString:@"int before"].location) == nil,
                @"visible-range pass omits spans outside the requested viewport");

    NSRange before = [text rangeOfString:@"before"];
    NSString *editedText = [text stringByReplacingCharactersInRange:before
                                                        withString:@"changed"];
    batch = [cache updateText:editedText
                 editedRange:before
              changeInLength:1
                shouldCancel:nil
                       error:&error];
    LucidExpect(batch != nil && batch.scannedLineCount == 1,
                @"unchanged end state limits an ordinary edit to one line");

    NSRange changedWord = [editedText rangeOfString:@"changed"];
    NSString *cancelledText = [editedText stringByReplacingCharactersInRange:changedWord
                                                                   withString:@"before"];
    __block NSUInteger cancellationChecks = 0;
    LucidHighlightBatch *cancelledBatch = [cache updateText:cancelledText
                                               editedRange:changedWord
                                            changeInLength:-1
                                              shouldCancel:^BOOL{
        return ++cancellationChecks >= 2;
    }
                                                       error:&error];
    LucidExpect(cancelledBatch == nil && error == nil,
                @"stale incremental passes cancel without changing the cache");

    NSRange opener = [editedText rangeOfString:@"/*"];
    NSString *withoutOpener = [editedText stringByReplacingCharactersInRange:opener withString:@""];
    batch = [cache updateText:withoutOpener
                 editedRange:opener
              changeInLength:-2
                shouldCancel:nil
                       error:&error];
    LucidExpect(batch != nil && error == nil, @"comment edit updates cache: %@", error);
    LucidExpect(batch.scannedLineCount < 6,
                @"cache stops after comment state converges (%lu lines)",
                (unsigned long)batch.scannedLineCount);
    inside = [withoutOpener rangeOfString:@"inside"];
    insideScope = LucidIncrementalScopeAt(batch, inside.location);
    LucidExpect(insideScope == nil,
                @"removing comment opener clears comment scope, got %@", insideScope);

    NSRange insideRange = [withoutOpener rangeOfString:@"inside"];
    NSUInteger insertion = NSMaxRange(insideRange);
    NSString *withLineBreak = [withoutOpener stringByReplacingCharactersInRange:NSMakeRange(insertion, 0)
                                                                        withString:@"\n"];
    batch = [cache updateText:withLineBreak
                 editedRange:NSMakeRange(insertion, 0)
              changeInLength:1
                shouldCancel:nil
                       error:&error];
    LucidExpect(batch != nil && error == nil, @"newline edit updates cached offsets: %@", error);
    NSRange tailKeyword = [withLineBreak rangeOfString:@"int tail"];
    NSString *tailScope = LucidIncrementalScopeAt(batch, tailKeyword.location);
    LucidExpect([tailScope hasPrefix:@"storage.type"],
                @"newline edits repaint shifted suffix, got %@", tailScope);
}

static void TestObjectiveCAndCpp(void) {
    NSString *dir = LucidTestSyntaxDirectory(0, NULL);
    LucidTestRegistry *registry = [[LucidTestRegistry alloc] initWithDirectory:dir];

    LucidSyntax *objc = [registry syntaxNamed:@"Objective-C.lucid-syntax"];
    LucidExpect(objc != nil, @"Objective-C syntax loads");
    LucidExpect(objc.warnings.count == 0, @"Objective-C has no warnings: %@", objc.warnings);

    NSString *objcCode = @"@interface Foo : NSObject\n"
                          "- (void)greet;\n"
                          "NSString *s = @\"hi %@\";\n"
                          "BOOL ok = YES;\n";
    NSArray<NSString *> *scopes = LucidHighlight(objc, objcCode, registry);
    LucidExpectScope(objcCode, scopes, @"@interface", @"storage.type.objc", @"ObjC interface");
    LucidExpectScope(objcCode, scopes, @"Foo", @"entity.name.type.objc", @"ObjC class name");
    LucidExpectScope(objcCode, scopes, @"NSObject", @"support.class.cocoa", @"ObjC base class");
    LucidExpectScope(objcCode, scopes, @"greet", @"entity.name.function.objc", @"ObjC method");
    LucidExpectScope(objcCode, scopes, @"NSString", @"support.class.cocoa", @"ObjC NSString");
    LucidExpectScope(objcCode, scopes, @"hi", @"string.quoted.double.objc", @"ObjC string");
    LucidExpectScope(objcCode, scopes, @"%@", @"constant.other.placeholder.objc", @"ObjC format");
    LucidExpectScope(objcCode, scopes, @"BOOL", @"storage.type.objc", @"ObjC BOOL");
    LucidExpectScope(objcCode, scopes, @"YES", @"constant.language.objc", @"ObjC YES");

    LucidSyntax *cpp = [registry syntaxNamed:@"C++.lucid-syntax"];
    LucidExpect(cpp != nil, @"C++ syntax loads");
    LucidExpect(cpp.warnings.count == 0, @"C++ has no warnings: %@", cpp.warnings);
    NSString *cppCode = @"namespace ns {\n"
                         "auto s = R\"delim(hello )\" world)delim\";\n"
                         "std::vector<int> v;\n"
                         "}\n";
    scopes = LucidHighlight(cpp, cppCode, registry);
    LucidExpectScope(cppCode, scopes, @"namespace", @"storage.type.c++", @"C++ namespace keyword");
    LucidExpectScope(cppCode, scopes, @"ns", @"entity.name.namespace.c++", @"C++ namespace name");
    LucidExpectScope(cppCode, scopes, @"hello", @"string.quoted.raw.c++", @"raw string content");
    LucidExpectScope(cppCode, scopes, @"world", @"string.quoted.raw.c++", @"raw string middle");
    LucidExpectScope(cppCode, scopes, @"vector", @"support.type.c++", @"C++ vector");
    LucidExpectScope(cppCode, scopes, @"int", @"storage.type.c++", @"C++ int");
}

static void TestMarkdown(void) {
    NSString *dir = LucidTestSyntaxDirectory(0, NULL);
    LucidTestRegistry *registry = [[LucidTestRegistry alloc] initWithDirectory:dir];
    LucidSyntax *md = [registry syntaxNamed:@"Markdown.lucid-syntax"];
    LucidExpect(md != nil, @"Markdown syntax loads");
    LucidExpect(md.warnings.count == 0, @"Markdown has no warnings: %@", md.warnings);

    NSString *text =
        @"# Title\n"
         "\n"
         "**bold** and `code` and [link](https://example.com)\n"
         "\n"
         "> quote *em*\n"
         "\n"
         "```c\n"
         "int main(void) { return 0; }\n"
         "```\n"
         "\n"
         "- item\n"
         "## After\n";
    NSArray<NSString *> *scopes = LucidHighlight(md, text, registry);
    LucidExpectScope(text, scopes, @"#", @"punctuation.definition.heading.markdown", @"heading marker");
    LucidExpectScope(text, scopes, @"Title", @"markup.heading.markdown", @"heading text");
    LucidExpectScope(text, scopes, @"bold", @"markup.bold.markdown", @"bold");
    LucidExpectScope(text, scopes, @"code", @"markup.raw.inline.markdown", @"inline code");
    LucidExpectScope(text, scopes, @"link", @"markup.link.label.markdown", @"link label");
    LucidExpectScope(text, scopes, @"https://example.com", @"markup.link.url.markdown", @"link url");
    LucidExpectScope(text, scopes, @"quote", @"markup.quote.markdown", @"blockquote");
    LucidExpectScope(text, scopes, @"em", @"markup.italic.markdown", @"italic in quote");

    // Inside the fenced C block the embedded C grammar takes over.
    LucidExpectScope(text, scopes, @"return", @"keyword.control.c", @"embedded C keyword");
    LucidExpectScope(text, scopes, @"main", @"variable.function.c", @"embedded C function");
    LucidExpectScope(text, scopes, @"-", @"punctuation.definition.list.markdown", @"list marker");
    LucidExpectScope(text, scopes, @"After", @"markup.heading.markdown", @"markdown after fence");

    // A fence without a language still spans lines as raw block.
    NSString *plainFence = @"```\nnot highlighted\n```\nafter\n";
    scopes = LucidHighlight(md, plainFence, registry);
    LucidExpectScope(plainFence, scopes, @"not highlighted", @"markup.raw.block.markdown", @"plain fence");
    LucidExpectScope(plainFence, scopes, @"after", @"", @"text after plain fence");
}

static void TestYAMLMakeAndGitConfig(void) {
    NSString *dir = LucidTestSyntaxDirectory(0, NULL);
    LucidTestRegistry *registry = [[LucidTestRegistry alloc] initWithDirectory:dir];

    LucidSyntax *yaml = [registry syntaxNamed:@"YAML.lucid-syntax"];
    LucidExpect(yaml != nil && yaml.warnings.count == 0, @"YAML loads cleanly: %@", yaml.warnings);
    NSString *yamlText = @"name: Lucid\n"
                          "list:\n"
                          "  - item\n"
                          "enabled: true\n"
                          "count: 42\n"
                          "quoted: \"hi\"\n"
                          "# comment\n";
    NSArray<NSString *> *scopes = LucidHighlight(yaml, yamlText, registry);
    LucidExpectScope(yamlText, scopes, @"name", @"entity.name.tag.yaml", @"YAML key");
    LucidExpectScope(yamlText, scopes, @"- item", @"punctuation.separator.list.yaml", @"YAML list marker");
    LucidExpectScope(yamlText, scopes, @"item", @"", @"YAML list value");
    LucidExpectScope(yamlText, scopes, @"true", @"constant.language.yaml", @"YAML boolean");
    LucidExpectScope(yamlText, scopes, @"42", @"constant.numeric.yaml", @"YAML number");
    LucidExpectScope(yamlText, scopes, @"hi", @"string.quoted.double.yaml", @"YAML string");
    LucidExpectScope(yamlText, scopes, @"# comment", @"comment.line.number-sign.yaml", @"YAML comment");

    LucidSyntax *make = [registry syntaxNamed:@"Makefile.lucid-syntax"];
    LucidExpect(make != nil && make.warnings.count == 0, @"Makefile loads cleanly: %@", make.warnings);
    NSString *makeText = @"# comment\n"
                          "CC := clang\n"
                          "all: main.o\n"
                          "\t$(wildcard *.c)\n";
    scopes = LucidHighlight(make, makeText, registry);
    LucidExpectScope(makeText, scopes, @"# comment", @"comment.line.number-sign.makefile", @"make comment");
    LucidExpectScope(makeText, scopes, @"CC", @"variable.other.makefile", @"make variable");
    LucidExpectScope(makeText, scopes, @":=", @"keyword.operator.assignment.makefile", @"make assignment");
    LucidExpectScope(makeText, scopes, @"all", @"entity.name.function.target.makefile", @"make target");
    LucidExpectScope(makeText, scopes, @"wildcard", @"support.function.makefile", @"make function");

    LucidSyntax *git = [registry syntaxNamed:@"GitConfig.lucid-syntax"];
    LucidExpect(git != nil && git.warnings.count == 0, @"GitConfig loads cleanly: %@", git.warnings);
    NSString *gitText = @"[core]\n"
                         "\teditor = vim\n"
                         "\tbare = true\n";
    scopes = LucidHighlight(git, gitText, registry);
    LucidExpectScope(gitText, scopes, @"core", @"entity.name.section.git-config", @"git section");
    LucidExpectScope(gitText, scopes, @"editor", @"entity.name.tag.git-config", @"git key");
    LucidExpectScope(gitText, scopes, @"true", @"constant.language.git-config", @"git boolean");
}

static int LucidRunTests(int argc, const char *argv[]) {
    NSString *dir = LucidTestSyntaxDirectory(argc, argv);
    if (!dir) {
        fprintf(stderr, "FAIL: cannot locate Resources/Syntaxes\n");
        return 1;
    }
    fprintf(stderr, "Using syntax directory: %s\n", dir.UTF8String);

    // All grammar files must parse without warnings.
    LucidTestRegistry *registry = [[LucidTestRegistry alloc] initWithDirectory:dir];
    LucidExpect(registry.byFile.count >= 9, @"all syntax files loaded (%lu)", (unsigned long)registry.byFile.count);
    for (NSString *name in registry.byFile) {
        LucidSyntax *syntax = [[registry byFile] objectForKey:name];
        LucidExpect(syntax.warnings.count == 0, @"%@ has no warnings: %@", name, syntax.warnings);
    }

    TestParserAndInlineSyntax();
    TestC();
    TestIncrementalHighlightCache(registry);
    TestObjectiveCAndCpp();
    TestMarkdown();
    TestYAMLMakeAndGitConfig();

    fprintf(stderr, "%d checks, %d failures\n", gChecks, gFailures);
    return gFailures == 0 ? 0 : 1;
}

int main(int argc, const char *argv[]) {
#if defined(LUCID_NO_POOL)
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
    (void)pool;
    int code = LucidRunTests(argc, argv);
    fflush(stderr);
    _exit(code);
#else
    @autoreleasepool {
        return LucidRunTests(argc, argv);
    }
#endif
}
