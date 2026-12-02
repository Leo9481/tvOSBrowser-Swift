#import "BrowserApplicationEventShim.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

NSNotificationName const BrowserGlobalSelectPressEndedNotification = @"BrowserGlobalSelectPressEndedNotification";
NSNotificationName const BrowserGlobalDPadPressEndedNotification = @"BrowserGlobalDPadPressEndedNotification";

static BOOL sScrubTracking = NO;
static CGFloat sPendingScrubPixels = 0.0;
static CGPoint sLastTouchLocation = {0, 0};
static CFTimeInterval sLastArrowPressTimestamp = 0.0;
static UIPressType sLastArrowPressType = (UIPressType)-1;
static CGFloat const kNativeScrubPixelStep = 18.0;
static CFTimeInterval const kNativeArrowDoubleTapInterval = 0.35;

static UIViewController<BrowserNativeVideoPlayerEventTarget> * _Nullable BrowserFindEventTargetInVC(UIViewController * _Nullable vc) {
    if (vc == nil) {
        return nil;
    }
    if ([vc conformsToProtocol:@protocol(BrowserNativeVideoPlayerEventTarget)]) {
        return (UIViewController<BrowserNativeVideoPlayerEventTarget> *)vc;
    }
    if (vc.presentedViewController != nil) {
        UIViewController<BrowserNativeVideoPlayerEventTarget> *match = BrowserFindEventTargetInVC(vc.presentedViewController);
        if (match != nil) {
            return match;
        }
    }
    for (UIViewController *child in vc.childViewControllers) {
        UIViewController<BrowserNativeVideoPlayerEventTarget> *match = BrowserFindEventTargetInVC(child);
        if (match != nil) {
            return match;
        }
    }
    if ([vc isKindOfClass:[UINavigationController class]]) {
        UIViewController<BrowserNativeVideoPlayerEventTarget> *match = BrowserFindEventTargetInVC(((UINavigationController *)vc).visibleViewController);
        if (match != nil) {
            return match;
        }
    }
    if ([vc isKindOfClass:[UITabBarController class]]) {
        UIViewController<BrowserNativeVideoPlayerEventTarget> *match = BrowserFindEventTargetInVC(((UITabBarController *)vc).selectedViewController);
        if (match != nil) {
            return match;
        }
    }
    return nil;
}

static UIViewController<BrowserNativeVideoPlayerEventTarget> * _Nullable BrowserFindPresentedNativeVideoPlayer(UIApplication *application) {
    for (UIScene *scene in application.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        for (UIWindow *window in windowScene.windows) {
            if (window.hidden || window.rootViewController == nil) {
                continue;
            }
            UIViewController<BrowserNativeVideoPlayerEventTarget> *match = BrowserFindEventTargetInVC(window.rootViewController);
            if (match != nil) {
                return match;
            }
        }
    }
    return nil;
}

@implementation UIApplication (BrowserApplicationEventShim)

+ (void)load {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Method original = class_getInstanceMethod(self, @selector(sendEvent:));
        Method replacement = class_getInstanceMethod(self, @selector(browser_sendEvent:));
        if (original != NULL && replacement != NULL) {
            method_exchangeImplementations(original, replacement);
        }
    });
}

- (void)browser_sendEvent:(UIEvent *)event {
    UIViewController<BrowserNativeVideoPlayerEventTarget> *nativePlayer = BrowserFindPresentedNativeVideoPlayer(self);

    if (event.type == UIEventTypeTouches) {
        for (UITouch *touch in event.allTouches) {
            if (touch.type != UITouchTypeIndirect) {
                continue;
            }
            CGPoint location = [touch locationInView:nil];
            if (touch.phase == UITouchPhaseBegan) {
                sScrubTracking = (nativePlayer != nil);
                sPendingScrubPixels = 0.0;
                sLastTouchLocation = location;
                continue;
            }
            if (!sScrubTracking || nativePlayer == nil) {
                continue;
            }
            if (touch.phase == UITouchPhaseMoved) {
                CGFloat deltaX = location.x - sLastTouchLocation.x;
                sLastTouchLocation = location;
                sPendingScrubPixels += deltaX;
                while (fabs(sPendingScrubPixels) >= kNativeScrubPixelStep) {
                    CGFloat step = sPendingScrubPixels > 0.0 ? kNativeScrubPixelStep : -kNativeScrubPixelStep;
                    [nativePlayer scrubByHorizontalDelta:step];
                    sPendingScrubPixels -= step;
                }
            }
            if (touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled) {
                sScrubTracking = NO;
                sPendingScrubPixels = 0.0;
            }
        }
        [self browser_sendEvent:event];
        return;
    }

    if (event.type != UIEventTypePresses || ![event isKindOfClass:[UIPressesEvent class]]) {
        [self browser_sendEvent:event];
        return;
    }

    NSSet<UIPress *> *presses = ((UIPressesEvent *)event).allPresses;
    if (nativePlayer != nil) {
        for (UIPress *press in presses) {
            if (press.type == UIPressTypeMenu && press.phase == UIPressPhaseBegan) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [nativePlayer dismissViewControllerAnimated:YES completion:nil];
                });
                return;
            }
            if ((press.type == UIPressTypePlayPause || press.type == UIPressTypeSelect) && press.phase == UIPressPhaseEnded) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [nativePlayer togglePlayback];
                });
                return;
            }
            if ((press.type == UIPressTypeLeftArrow || press.type == UIPressTypeRightArrow) && press.phase == UIPressPhaseEnded) {
                CFTimeInterval now = CACurrentMediaTime();
                BOOL isDoubleTap = (sLastArrowPressType == press.type) &&
                                   ((now - sLastArrowPressTimestamp) <= kNativeArrowDoubleTapInterval);
                sLastArrowPressType = press.type;
                sLastArrowPressTimestamp = now;
                if (isDoubleTap) {
                    NSTimeInterval delta = (press.type == UIPressTypeRightArrow) ? 5.0 : -5.0;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [nativePlayer skipByInterval:delta];
                    });
                    sLastArrowPressType = (UIPressType)-1;
                    sLastArrowPressTimestamp = 0.0;
                }
                return;
            }
        }
    }

    [self browser_sendEvent:event];

    // Always report arrow release/cancel so WebKit's responder chain can never leave D-pad repeat stuck.
    for (UIPress *press in presses) {
        BOOL isArrow = (press.type == UIPressTypeUpArrow ||
                        press.type == UIPressTypeDownArrow ||
                        press.type == UIPressTypeLeftArrow ||
                        press.type == UIPressTypeRightArrow);
        if (isArrow && (press.phase == UIPressPhaseEnded || press.phase == UIPressPhaseCancelled)) {
            [NSNotificationCenter.defaultCenter postNotificationName:BrowserGlobalDPadPressEndedNotification
                                                              object:nil
                                                            userInfo:@{@"type": @(press.type)}];
        }
    }

    for (UIPress *press in presses) {
        if (press.type == UIPressTypeSelect && press.phase == UIPressPhaseEnded) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSNotificationCenter.defaultCenter postNotificationName:BrowserGlobalSelectPressEndedNotification
                                                                  object:nil];
            });
            break;
        }
    }
}

@end
