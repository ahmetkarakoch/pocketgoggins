#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <notify.h>
#import <objc/runtime.h>

static BOOL gShortsVisible = NO;
static NSHashTable *gVisibleShortsVCs = nil;
static NSMutableSet<NSValue *> *gHookedAppearMethods = nil;
static NSMutableSet<NSValue *> *gHookedDisappearMethods = nil;

static NSArray<NSString *> *PGShortsControllerNames(void) {
    return @[
        @"YTShortsPlayerViewController",
        @"YTReelWatchRootViewController",
        @"YTAppReelWatchRootViewController",
        @"YTReelContainerViewController",
        @"YTReelPlayerViewController",
    ];
}

static BOOL PGIsShortsController(id vc) {
    if (!vc) return NO;
    for (NSString *name in PGShortsControllerNames()) {
        Class cls = NSClassFromString(name);
        if (cls && [vc isKindOfClass:cls]) {
            return YES;
        }
    }
    return NO;
}

static void PGSetShortsActive(BOOL active) {
    if (active == gShortsVisible) return;
    gShortsVisible = active;
    notify_post(active ? "com.jealousai.shorts.opened" : "com.jealousai.shorts.closed");
}

static void PGRefreshShortsVisibility(void) {
    BOOL hasVisible = (gVisibleShortsVCs.count > 0);
    PGSetShortsActive(hasVisible);
}

static void PGHookMethodIfNeeded(Class cls, SEL sel, NSMutableSet<NSValue *> *hookedSet, BOOL isAppear) {
    if (!cls) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    NSValue *key = [NSValue valueWithPointer:m];
    if ([hookedSet containsObject:key]) return;
    [hookedSet addObject:key];

    IMP origIMP = method_getImplementation(m);
    id block = ^(id self, BOOL animated) {
        if (origIMP) {
            ((void (*)(id, SEL, BOOL))origIMP)(self, sel, animated);
        }
        if (PGIsShortsController(self)) {
            if (isAppear) {
                [gVisibleShortsVCs addObject:self];
            } else {
                [gVisibleShortsVCs removeObject:self];
            }
            PGRefreshShortsVisibility();
        }
    };
    method_setImplementation(m, imp_implementationWithBlock(block));
}

static void PGInstallShortsHooks(void) {
    @try {
        for (NSString *name in PGShortsControllerNames()) {
            Class cls = NSClassFromString(name);
            if (!cls) continue;
            PGHookMethodIfNeeded(cls, @selector(viewDidAppear:), gHookedAppearMethods, YES);
            PGHookMethodIfNeeded(cls, @selector(viewDidDisappear:), gHookedDisappearMethods, NO);
        }
    } @catch (NSException *ex) {
        NSLog(@"[PocketGogginsShorts] hook err: %@", ex);
    }
}

__attribute__((constructor))
static void PocketGogginsShortsInit(void) {
    gVisibleShortsVCs = [NSHashTable weakObjectsHashTable];
    gHookedAppearMethods = [NSMutableSet set];
    gHookedDisappearMethods = [NSMutableSet set];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        PGInstallShortsHooks();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        PGInstallShortsHooks();
    });

    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification * _Nonnull note) {
        PGInstallShortsHooks();
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification * _Nonnull note) {
        [gVisibleShortsVCs removeAllObjects];
        PGSetShortsActive(NO);
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillTerminateNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification * _Nonnull note) {
        [gVisibleShortsVCs removeAllObjects];
        PGSetShortsActive(NO);
    }];
}
