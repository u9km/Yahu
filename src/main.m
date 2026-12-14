#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include "nyxlog.h"

// ══════════════════════════════════════════════════════════════════
// Config
// ══════════════════════════════════════════════════════════════════
#define DUMP_METHODS      0     // 1 = include methods (bigger file, slower)
#define START_DELAY       25    // seconds after launch
#define CLIPBOARD_MAX     4000  // max lines copied to clipboard

// ══════════════════════════════════════════════════════════════════
// Helpers
// ══════════════════════════════════════════════════════════════════
static NSString* docsPath(void) {
    NSArray* paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                          NSUserDomainMask, YES);
    return [paths firstObject];
}

// Dump all classes whose image path contains `imageFilter`
// imageFilter = nil → dump every class in the process
static void dump_classes(NSString* outPath, NSString* imageFilter) {
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) {
        NyxLog("[dump] objc_getClassList returned %d", count);
        return;
    }

    Class* classes = (Class*)malloc(count * sizeof(Class));
    if (!classes) {
        NyxLog("[dump] malloc failed for %d classes", count);
        return;
    }

    count = objc_getClassList(classes, count);
    NyxLog("[dump] scanning %d classes (filter='%@')", count, imageFilter ?: @"none");

    FILE* f = fopen(outPath.UTF8String, "w");
    if (!f) {
        NyxLog("[dump] cannot open %@", outPath);
        free(classes);
        return;
    }

    fprintf(f, "// Total classes in process: %d\n", count);
    fprintf(f, "// Filter: %s\n", imageFilter ? imageFilter.UTF8String : "(all)");
    fprintf(f, "// Date: %s\n\n", [[NSDate date].description UTF8String]);

    int written = 0;
    size_t filterLen = imageFilter ? strlen(imageFilter.UTF8String) : 0;
    const char* filterStr = filterLen > 0 ? imageFilter.UTF8String : NULL;

    for (int i = 0; i < count; i++) {
        Class cls = classes[i];
        const char* name = class_getName(cls);
        if (!name) continue;

        if (filterStr) {
            const char* image = class_getImageName(cls);
            if (!image || !strstr(image, filterStr)) continue;
        }

        Class super = class_getSuperclass(cls);
        const char* superName = super ? class_getName(super) : NULL;

        if (superName) {
            fprintf(f, "%s : %s\n", name, superName);
        } else {
            fprintf(f, "%s\n", name);
        }

#if DUMP_METHODS
        // Instance methods
        unsigned int mcount = 0;
        Method* methods = class_copyMethodList(cls, &mcount);
        if (methods) {
            for (unsigned int m = 0; m < mcount; m++) {
                const char* sel = sel_getName(method_getName(methods[m]));
                if (sel) fprintf(f, "  - %s\n", sel);
            }
            free(methods);
        }
        // Class methods
        Class meta = object_getClass(cls);
        if (meta && meta != cls) {
            unsigned int cmcount = 0;
            Method* cms = class_copyMethodList(meta, &cmcount);
            if (cms) {
                for (unsigned int m = 0; m < cmcount; m++) {
                    const char* sel = sel_getName(method_getName(cms[m]));
                    if (sel) fprintf(f, "  + %s\n", sel);
                }
                free(cms);
            }
        }
#endif

        fprintf(f, "\n");
        written++;
    }

    fclose(f);
    free(classes);

    NyxLog("[dump] ✓ %d classes → %@", written, [outPath lastPathComponent]);
}

static void dump_images(NSString* outPath) {
    uint32_t count = _dyld_image_count();
    FILE* f = fopen(outPath.UTF8String, "w");
    if (!f) return;

    fprintf(f, "// Loaded images: %u\n\n", count);
    for (uint32_t i = 0; i < count; i++) {
        const char* name = _dyld_get_image_name(i);
        if (!name) continue;
        const struct mach_header* hdr = _dyld_get_image_header(i);
        intptr_t slide = _dyld_get_image_vmaddr_slide(i);
        fprintf(f, "[%u] base=%p slide=0x%lx\n    %s\n\n",
                i, (void*)hdr, (unsigned long)slide, name);
    }
    fclose(f);
    NyxLog("[dump] ✓ %u images → nyx_images.txt", count);
}

// Copy first N lines of a file to clipboard (main thread)
static void copy_to_clipboard(NSString* path, int max) {
    NSString* content = [NSString stringWithContentsOfFile:path
                                                  encoding:NSUTF8StringEncoding
                                                     error:nil];
    if (!content) return;

    NSArray* lines = [content componentsSeparatedByString:@"\n"];
    NSMutableString* sb = [NSMutableString string];
    int taken = 0;
    for (NSString* line in lines) {
        if (taken >= max) break;
        if (line.length == 0) continue;
        [sb appendString:line];
        [sb appendString:@"\n"];
        taken++;
    }

    NSString* toCopy = [sb copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIPasteboard generalPasteboard].string = toCopy;
        NyxLog("[clipboard] copied %d lines", taken);
    });
}

// ══════════════════════════════════════════════════════════════════
// Main dump routine
// ══════════════════════════════════════════════════════════════════
static void run_dump(void) {
    NyxLog("══════════════════════════════");
    NyxLog("  ClassDump starting");
    NyxLog("══════════════════════════════");

    NSString* docs = docsPath();
    if (!docs) {
        NyxLog("[dump] no Documents dir");
        return;
    }
    NyxLog("Documents: %@", docs);

    // 1. All loaded images
    dump_images([docs stringByAppendingPathComponent:@"nyx_images.txt"]);

    // 2. All classes (everything in process)
    NSString* allPath  = [docs stringByAppendingPathComponent:@"nyx_classes_all.txt"];
    dump_classes(allPath, nil);

    // 3. Game classes only
    NSString* gamePath = [docs stringByAppendingPathComponent:@"nyx_classes_game.txt"];
    dump_classes(gamePath, @"ShadowTrackerExtra");

    // 4. Filtered dumps — anticheat, SDKs, slua
    NSArray* filters = @[@"Higgs", @"Anogs", @"Tss", @"MSDK", @"slua", @"Lua", @"BRPlayer", @"STExtra"];
    for (NSString* f in filters) {
        NSString* path = [docs stringByAppendingPathComponent:
            [NSString stringWithFormat:@"nyx_classes_%@.txt", f]];
        dump_classes(path, f);
    }

    // 5. Copy game classes to clipboard (immediate access)
    copy_to_clipboard(gamePath, CLIPBOARD_MAX);

    NyxLog("══════════════════════════════");
    NyxLog("  ✓ Dump complete");
    NyxLog("  Check Files app → PUBG");
    NyxLog("  or paste from clipboard");
    NyxLog("══════════════════════════════");
}

// ══════════════════════════════════════════════════════════════════
// Constructor
// ══════════════════════════════════════════════════════════════════
__attribute__((constructor))
static void nyx_init(void) {
    NyxLogInit();
    NyxLog("══════════════════════════════");
    NyxLog("  NyxClassDump — loaded");
    NyxLog("  dump in %d seconds", START_DELAY);
    NyxLog("══════════════════════════════");

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)START_DELAY * NSEC_PER_SEC),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool { run_dump(); }
    });
}
