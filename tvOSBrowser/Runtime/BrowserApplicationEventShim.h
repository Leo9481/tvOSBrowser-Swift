#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const BrowserGlobalSelectPressEndedNotification;
FOUNDATION_EXPORT NSNotificationName const BrowserGlobalDPadPressEndedNotification;

/// Implemented by the Swift native video player so `UIApplication.sendEvent:`
/// can forward remote scrub/play/skip/dismiss gestures reliably.
@protocol BrowserNativeVideoPlayerEventTarget <NSObject>

- (void)togglePlayback;
- (void)skipByInterval:(NSTimeInterval)delta;
- (void)scrubByHorizontalDelta:(CGFloat)delta;

@end

NS_ASSUME_NONNULL_END
