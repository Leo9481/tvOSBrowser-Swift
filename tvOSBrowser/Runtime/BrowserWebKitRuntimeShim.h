#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@protocol BrowserWebKitRuntimeDelegate <NSObject>

- (BOOL)runtimeWebViewShouldAllowNavigationRequest:(nullable NSURLRequest *)request
                                    navigationType:(NSInteger)navigationType
                                       isMainFrame:(BOOL)isMainFrame
    NS_SWIFT_NAME(runtimeWebViewShouldAllowNavigationRequest(_:navigationType:isMainFrame:));
- (void)runtimeWebViewDidRequestNewTabWithRequest:(nullable NSURLRequest *)request
                                   navigationType:(NSInteger)navigationType
    NS_SWIFT_NAME(runtimeWebViewDidRequestNewTab(with:navigationType:));
- (void)runtimeWebViewDidStartNavigation
    NS_SWIFT_NAME(runtimeWebViewDidStartNavigation());
- (void)runtimeWebViewDidFinishNavigation
    NS_SWIFT_NAME(runtimeWebViewDidFinishNavigation());
- (void)runtimeWebViewDidFailNavigationWithError:(NSError *)error
    NS_SWIFT_NAME(runtimeWebViewDidFailNavigation(withError:));
- (void)runtimeWebViewWebContentProcessDidTerminate
    NS_SWIFT_NAME(runtimeWebViewWebContentProcessDidTerminate());
- (void)runtimeWebViewDidUpdateEstimatedProgress:(double)progress
    NS_SWIFT_NAME(runtimeWebViewDidUpdateEstimatedProgress(_:));

@end

/// Minimal Objective-C runtime bridge for tvOS private WebKit APIs (`WKWebView`,
/// `WKWebViewConfiguration`, `WKWebsiteDataStore`, `WKUserContentController`,
/// `WKContentRuleListStore`, `WKContentWorld`, and `WebCoreNSURLSessionTaskTransactionMetrics`).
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

#pragma mark - Content Blocking (Instance)

/// Removes every user script and content rule list, then re-adds the base scripts.
/// Does not remove script message handlers.
- (void)resetContentBlocking NS_SWIFT_NAME(resetContentBlocking());

/// Adds a user script at document start. `worldName`: nil = page world, else a named world.
- (void)addUserScript:(NSString *)source
        mainFrameOnly:(BOOL)mainFrameOnly
         contentWorld:(nullable NSString *)worldName
    NS_SWIFT_NAME(addUserScript(_:mainFrameOnly:contentWorld:));

/// Adds a compiled rule list from the shim's in-memory cache. Synchronous; NO if not cached.
- (BOOL)addContentRuleListWithIdentifier:(NSString *)identifier
    NS_SWIFT_NAME(addContentRuleList(withIdentifier:));

/// Registers a reply-capable script message handler in a named world (or page world if nil).
- (BOOL)addMessageHandlerNamed:(NSString *)name
                  contentWorld:(nullable NSString *)worldName
                       handler:(void (^)(id _Nullable body, void (^reply)(id _Nullable result)))handler
    NS_SWIFT_NAME(addMessageHandler(named:contentWorld:handler:));

#pragma mark - Content Blocking (Class / Store)

+ (NSString *)contentBlockingCapabilityReport;

+ (void)compileRuleListWithIdentifier:(NSString *)identifier
                                 json:(NSString *)json
                           completion:(void (^)(BOOL ok, NSString * _Nullable error))completion
    NS_SWIFT_NAME(compileRuleList(withIdentifier:json:completion:));

+ (void)ruleListExistsWithIdentifier:(NSString *)identifier
                          completion:(void (^)(BOOL exists))completion
    NS_SWIFT_NAME(ruleListExists(withIdentifier:completion:));

+ (void)removeRuleListWithIdentifier:(NSString *)identifier
                          completion:(void (^ _Nullable)(void))completion
    NS_SWIFT_NAME(removeRuleList(withIdentifier:completion:));

+ (void)availableRuleListIdentifiers:(void (^)(NSArray<NSString *> *identifiers))completion
    NS_SWIFT_NAME(availableRuleListIdentifiers(completion:));

#pragma mark - Website Data Store & Cookies

+ (void)getAllCookiesWithCompletion:(void (^)(NSArray<NSHTTPCookie *> *cookies))completion;
+ (void)setCookies:(NSArray<NSHTTPCookie *> *)cookies completion:(void (^ _Nullable)(void))completion;
+ (void)clearCachedDataWithCompletion:(void (^ _Nullable)(void))completion;
+ (void)clearCookiesWithCompletion:(void (^ _Nullable)(void))completion;
+ (void)resetWebsiteDataWithCompletion:(void (^ _Nullable)(void))completion;

@end

NS_ASSUME_NONNULL_END
