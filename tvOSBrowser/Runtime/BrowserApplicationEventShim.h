#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const BrowserGlobalSelectPressEndedNotification
    NS_SWIFT_NAME(browserGlobalSelectPressEnded);
FOUNDATION_EXPORT NSNotificationName const BrowserGlobalDPadPressEndedNotification
    NS_SWIFT_NAME(browserGlobalDPadPressEnded);

/// Implemented by the Swift native video player so `UIApplication.sendEvent:`
/// can forward remote scrub/play/skip/dismiss gestures reliably.
@protocol BrowserNativeVideoPlayerEventTarget <NSObject>

- (void)togglePlayback NS_SWIFT_NAME(togglePlayback());
- (void)skipByInterval:(NSTimeInterval)delta NS_SWIFT_NAME(skip(byInterval:));
- (void)scrubByHorizontalDelta:(CGFloat)delta NS_SWIFT_NAME(scrub(byHorizontalDelta:));

@end

NS_ASSUME_NONNULL_END
