#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <os/log.h>
#include <stdarg.h>
#include <stdio.h>
#include <pthread.h>
#include "nyxlog.h"

static UILabel*        g_logLabel = nil;
static NSMutableArray<NSString*>* g_logLines = nil;
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static const NSUInteger MAX_LINES = 20;

static void ensure_overlay(void) {
    if (g_logLabel) return;
    dispatch_sync(dispatch_get_main_queue(), ^{
        if (g_logLabel) return;
        UIWindow* win = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        win.windowLevel = UIWindowLevelAlert + 100;
        win.backgroundColor = [UIColor clearColor];
        win.userInteractionEnabled = NO;
        UIViewController* vc = [[UIViewController alloc] init];
        vc.view.backgroundColor = [UIColor clearColor];
        win.rootViewController = vc;
        [win makeKeyAndVisible];

        CGRect s = [UIScreen mainScreen].bounds;
        UILabel* lbl = [[UILabel alloc] initWithFrame:CGRectMake(6, 50, s.size.width - 12, 260)];
        lbl.backgroundColor = [UIColor colorWithRed:0 green:0 blue:0 alpha:0.75];
        lbl.textColor = [UIColor colorWithRed:0.0 green:1.0 blue:0.4 alpha:1.0];
        lbl.font = [UIFont fontWithName:@"Menlo" size:9];
        lbl.numberOfLines = 0;
        lbl.layer.cornerRadius = 6;
        lbl.clipsToBounds = YES;
        lbl.text = @"";
        [vc.view addSubview:lbl];
        g_logLabel = lbl;
    });
}

static void update_overlay(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!g_logLabel) ensure_overlay();
        if (!g_logLabel) return;
        NSMutableString* s = [NSMutableString string];
        pthread_mutex_lock(&g_lock);
        NSUInteger n = g_logLines.count;
        NSUInteger start = n > MAX_LINES ? n - MAX_LINES : 0;
        for (NSUInteger i = start; i < n; i++) {
            [s appendString:g_logLines[i]];
            [s appendString:@"\n"];
        }
        pthread_mutex_unlock(&g_lock);
        g_logLabel.text = s;
    });
}

void NyxLogInit(void) {
    if (!g_logLines) g_logLines = [NSMutableArray array];
    ensure_overlay();
}

void NyxLog(const char* fmt, ...) {
    char buf[2048];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);

    os_log(OS_LOG_DEFAULT, "[Nyx] %{public}s", buf);

    NSDateFormatter* df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss";
    NSString* line = [NSString stringWithFormat:@"[%@] %s",
        [df stringFromDate:[NSDate date]], buf];

    pthread_mutex_lock(&g_lock);
    if (!g_logLines) g_logLines = [NSMutableArray array];
    [g_logLines addObject:line];
    if (g_logLines.count > 200) [g_logLines removeObjectAtIndex:0];
    pthread_mutex_unlock(&g_lock);

    update_overlay();

    // Also append to file
    static NSString* logPath = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString* docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                              NSUserDomainMask, YES) firstObject];
        if (docs) logPath = [docs stringByAppendingPathComponent:@"nyx_run.log"];
    });
    if (logPath) {
        FILE* f = fopen(logPath.UTF8String, "a");
        if (f) { fprintf(f, "%s\n", line.UTF8String); fclose(f); }
    }
}
