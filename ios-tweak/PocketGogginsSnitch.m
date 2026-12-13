#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>

@interface PG_FBSDisplayLayoutElement : NSObject
- (NSString *)bundleIdentifier;
- (BOOL)isUIApplicationElement;
@end

@interface PG_FBSDisplayLayout : NSObject
- (NSArray *)elements;
@end

@interface PG_FBSDisplayLayoutMonitorConfiguration : NSObject
+ (instancetype)configurationForDefaultMainDisplayMonitor;
- (void)setTransitionHandler:(void (^)(id monitor, id layout, id context))handler;
@end

@interface PG_FBSDisplayLayoutMonitor : NSObject
+ (instancetype)monitorWithConfiguration:(id)config;
@end

static id gLayoutMonitor = nil;
static NSString *gActiveApp = nil;
static dispatch_block_t gPendingClose = nil;
static BOOL gYouTubeForeground = NO;
static BOOL gShortsActive = NO;
static dispatch_block_t gPendingShortsClose = nil;
static dispatch_queue_t gSnitchQueue = nil;
static NSURLSession *gSession = nil;

static NSDictionary<NSString *, NSString *> *PGTrackedBundles(void) {
    static NSDictionary<NSString *, NSString *> *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = @{
            @"com.burbn.instagram": @"Instagram",
            @"com.zhiliaoapp.musically": @"TikTok",
            @"com.reddit.Reddit": @"Reddit",
            @"com.atebits.Tweetie2": @"Twitter",
            @"tv.twitch": @"Twitch",
            @"com.toyopagroup.picaboo": @"Snapchat",
        };
    });
    return map;
}

static NSString *PGBrainActivityURL(void) {
    NSString *base = @"http://YOUR-SERVER-IP:8000";
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.jealousai.ios.plist"];
    NSString *custom = prefs[@"jealous_brain_url"];
    if ([custom isKindOfClass:[NSString class]] && custom.length > 7) {
        base = [custom stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/ \n\r"]];
    }
    return [base stringByAppendingString:@"/activity"];
}

static void PGPostActivity(NSString *appName, NSString *status) {
    if (!appName.length) return;
    @try {
        NSURL *url = [NSURL URLWithString:PGBrainActivityURL()];
        if (!url) return;
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
        req.HTTPMethod = @"POST";
        req.timeoutInterval = 12;
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        NSDictionary *payload = @{
            @"device": @"iPhone",
            @"app": appName,
            @"status": status,
        };
        req.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
        [[gSession dataTaskWithRequest:req] resume];
    } @catch (NSException *ex) {
        NSLog(@"[PocketGogginsSnitch] post error: %@", ex);
    }
}

static void PGHandleLayout(id layout) {
    if (!layout || ![layout respondsToSelector:@selector(elements)]) return;
    NSDictionary<NSString *, NSString *> *tracked = PGTrackedBundles();
    NSString *detected = nil;
    BOOL ytVisible = NO;

    NSArray *elements = ((NSArray *(*)(id, SEL))objc_msgSend)(layout, @selector(elements));
    for (id el in elements) {
        if ([el respondsToSelector:@selector(isUIApplicationElement)] &&
            [el respondsToSelector:@selector(bundleIdentifier)]) {
            BOOL isApp = ((BOOL (*)(id, SEL))objc_msgSend)(el, @selector(isUIApplicationElement));
            if (!isApp) continue;
            NSString *bid = ((NSString *(*)(id, SEL))objc_msgSend)(el, @selector(bundleIdentifier));
            if ([bid isEqualToString:@"com.google.ios.youtube"]) {
                ytVisible = YES;
            }
            if (!detected && bid && tracked[bid]) {
                detected = tracked[bid];
            }
        }
    }

    dispatch_async(gSnitchQueue, ^{
        gYouTubeForeground = ytVisible;
        if (ytVisible) {
            if (gPendingShortsClose) {
                dispatch_block_cancel(gPendingShortsClose);
                gPendingShortsClose = nil;
            }
        } else if (gShortsActive && !gPendingShortsClose) {
            gPendingShortsClose = dispatch_block_create(0, ^{
                if (!gYouTubeForeground && gShortsActive) {
                    gShortsActive = NO;
                    gPendingShortsClose = nil;
                    PGPostActivity(@"YouTube Shorts", @"closed");
                }
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), gSnitchQueue, gPendingShortsClose);
        }

        if (detected) {
            if (gPendingClose) {
                dispatch_block_cancel(gPendingClose);
                gPendingClose = nil;
            }
            if (![gActiveApp isEqualToString:detected]) {
                if (gActiveApp) {
                    PGPostActivity(gActiveApp, @"closed");
                }
                gActiveApp = [detected copy];
                PGPostActivity(gActiveApp, @"opened");
            }
        } else if (gActiveApp && !gPendingClose) {
            NSString *closingApp = [gActiveApp copy];
            gPendingClose = dispatch_block_create(0, ^{
                if ([gActiveApp isEqualToString:closingApp]) {
                    gActiveApp = nil;
                    gPendingClose = nil;
                    PGPostActivity(closingApp, @"closed");
                }
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), gSnitchQueue, gPendingClose);
        }
    });
}

__attribute__((constructor))
static void PocketGogginsSnitchInit(void) {
    gSnitchQueue = dispatch_queue_create("com.jealousai.snitch.queue", DISPATCH_QUEUE_SERIAL);
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 12;
    gSession = [NSURLSession sessionWithConfiguration:cfg];

    int openToken = 0;
    notify_register_dispatch("com.jealousai.shorts.opened", &openToken, gSnitchQueue, ^(int token) {
        if (!gYouTubeForeground) return;
        if (gPendingShortsClose) {
            dispatch_block_cancel(gPendingShortsClose);
            gPendingShortsClose = nil;
        }
        if (!gShortsActive) {
            gShortsActive = YES;
            PGPostActivity(@"YouTube Shorts", @"opened");
        }
    });

    int closeToken = 0;
    notify_register_dispatch("com.jealousai.shorts.closed", &closeToken, gSnitchQueue, ^(int token) {
        if (gPendingShortsClose) {
            dispatch_block_cancel(gPendingShortsClose);
            gPendingShortsClose = nil;
        }
        if (gShortsActive) {
            gShortsActive = NO;
            PGPostActivity(@"YouTube Shorts", @"closed");
        }
    });

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), gSnitchQueue, ^{
        @try {
            dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_LAZY);
            Class configCls = NSClassFromString(@"FBSDisplayLayoutMonitorConfiguration");
            Class monitorCls = NSClassFromString(@"FBSDisplayLayoutMonitor");
            if (!configCls || !monitorCls) {
                NSLog(@"[PocketGogginsSnitch] FrontBoardServices classes unavailable.");
                return;
            }
            id config = [configCls configurationForDefaultMainDisplayMonitor];
            if (!config) return;
            [config setTransitionHandler:^(id monitor, id layout, id context) {
                @try {
                    PGHandleLayout(layout);
                } @catch (NSException *ex) {
                    NSLog(@"[PocketGogginsSnitch] handler error: %@", ex);
                }
            }];
            gLayoutMonitor = [monitorCls monitorWithConfiguration:config];
            NSLog(@"[PocketGogginsSnitch] SpringBoard layout monitor active.");
        } @catch (NSException *ex) {
            NSLog(@"[PocketGogginsSnitch] init error: %@", ex);
        }
    });
}
