#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@protocol BrowserWebKitRuntimeDelegate <NSObject>

- (BOOL)runtimeWebViewShouldAllowNavigationRequest:(nullable NSURLRequest *)request
                                    navigationType:(NSInteger)navigationType
                                       isMainFrame:(BOOL)isMainFrame;
- (void)runtimeWebViewDidRequestNewTabWithRequest:(nullable NSURLRequest *)request
                                   navigationType:(NSInteger)navigationType;
- (void)runtimeWebViewDidStartNavigation;
- (void)runtimeWebViewDidFinishNavigation;
- (void)runtimeWebViewDidFailNavigationWithError:(NSError *)error;
- (void)runtimeWebViewWebContentProcessDidTerminate;
- (void)runtimeWebViewDidUpdateEstimatedProgress:(double)progress;

@end

/// Minimal Objective-C runtime bridge for tvOS private WebKit APIs (`WKWebView`,
/// `WKWebViewConfiguration`, `WKWebsiteDataStore`, `WKUserContentController`,
/// and `WebCoreNSURLSessionTaskTransactionMetrics` privacy stance shim).
@interface BrowserWebKitRuntimeShim : NSObject

@property (nonatomic, weak, nullable) id<BrowserWebKitRuntimeDelegate> delegate;
@property (nonatomic, readonly, nullable) UIView *webView;
@property (nonatomic, readonly, nullable) UIScrollView *scrollView;
@property (nonatomic, readonly, nullable) NSURL *currentURL;
@property (nonatomic, readonly, copy, nullable) NSString *title;
@property (nonatomic, readonly) BOOL canGoBack;
@property (nonatomic, readonly) BOOL canGoForward;
@property (nonatomic, readonly) double estimatedProgress;

- (instancetype)initWithFrame:(CGRect)frame
                    userAgent:(nullable NSString *)userAgent
    allowsInlineMediaPlayback:(BOOL)allowsInlineMediaPlayback
                  userScripts:(NSArray<NSString *> *)userScripts NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (void)loadRequest:(NSURLRequest *)request;
- (void)reload;
- (void)stopLoading;
- (void)goBack;
- (void)goForward;
- (void)setCustomUserAgent:(nullable NSString *)userAgent;
- (BOOL)setPageZoom:(double)zoom;
- (void)pauseAllNativeMediaPlayback;

- (void)evaluateJavaScript:(NSString *)script
         completionHandler:(void (^)(NSString * _Nullable result, NSError * _Nullable error))completionHandler;

- (NSString *)runtimeMediaPreferenceReport;

+ (void)getAllCookiesWithCompletion:(void (^)(NSArray<NSHTTPCookie *> *cookies))completion;
+ (void)setCookies:(NSArray<NSHTTPCookie *> *)cookies completion:(void (^ _Nullable)(void))completion;
+ (void)clearCachedDataWithCompletion:(void (^ _Nullable)(void))completion;
+ (void)clearCookiesWithCompletion:(void (^ _Nullable)(void))completion;
+ (void)resetWebsiteDataWithCompletion:(void (^ _Nullable)(void))completion;

@end

NS_ASSUME_NONNULL_END
