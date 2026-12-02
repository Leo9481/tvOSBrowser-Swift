#import "BrowserWebKitRuntimeShim.h"

#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString * const kWKWebViewClassName = @"WKWebView";
static NSString * const kWKWebViewConfigurationClassName = @"WKWebViewConfiguration";
static NSString * const kWKWebsiteDataStoreClassName = @"WKWebsiteDataStore";
static NSString * const kWKUserContentControllerClassName = @"WKUserContentController";
static NSString * const kWKUserScriptClassName = @"WKUserScript";
static NSString * const kWKContentRuleListStoreClassName = @"WKContentRuleListStore";
static NSString * const kWKContentRuleListClassName = @"WKContentRuleList";
static NSString * const kWKContentWorldClassName = @"WKContentWorld";

static void *kBrowserEstimatedProgressKVOContext = &kBrowserEstimatedProgressKVOContext;

#pragma mark - WebCore Privacy Stance Shim

static NSInteger BrowserPrivacyStanceUnknown(__unused id self, __unused SEL _cmd) {
    return 0;
}

@interface BrowserWebCorePrivacyStanceShim : NSObject
@end

@implementation BrowserWebCorePrivacyStanceShim

+ (void)load {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class metricsClass = objc_getClass("WebCoreNSURLSessionTaskTransactionMetrics");
        if (metricsClass == Nil) {
            return;
        }

        const char *typeEncoding = "q@:";
        SEL privateSelector = NSSelectorFromString(@"_privacyStance");
        SEL publicSelector = NSSelectorFromString(@"privacyStance");

        if (class_getInstanceMethod(metricsClass, privateSelector) == NULL) {
            class_addMethod(metricsClass, privateSelector, (IMP)BrowserPrivacyStanceUnknown, typeEncoding);
        }
        if (class_getInstanceMethod(metricsClass, publicSelector) == NULL) {
            class_addMethod(metricsClass, publicSelector, (IMP)BrowserPrivacyStanceUnknown, typeEncoding);
        }
    });
}

@end

#pragma mark - WebKit Runtime Helpers

static void BrowserEnsureWebKitLoaded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (NSClassFromString(kWKWebViewClassName) != Nil) {
            return;
        }

        NSArray<NSString *> *candidatePaths = @[
            @"/System/Library/Frameworks/WebKit.framework/WebKit",
            @"/System/Library/PrivateFrameworks/WebKit.framework/WebKit",
            @"/System/Library/StagedFrameworks/Safari/WebKit.framework/WebKit",
        ];

        for (NSString *path in candidatePaths) {
            if (dlopen(path.UTF8String, RTLD_NOW | RTLD_GLOBAL) != NULL &&
                NSClassFromString(kWKWebViewClassName) != Nil) {
                break;
            }
        }
    });
}

static NSString * _Nullable BrowserStringFromJSResult(id _Nullable result) {
    if (result == nil || result == [NSNull null]) {
        return nil;
    }
    if ([result isKindOfClass:[NSString class]]) {
        return result;
    }
    if ([result respondsToSelector:@selector(stringValue)]) {
        return [result stringValue];
    }
    return [result description];
}

static void BrowserSetBoolSelector(id _Nullable object, NSString *selectorName, BOOL value) {
    if (object == nil || selectorName.length == 0) {
        return;
    }
    SEL selector = NSSelectorFromString(selectorName);
    if ([object respondsToSelector:selector]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(object, selector, value);
    }
}

static id _Nullable BrowserObjectGetter(id _Nullable object, NSString *selectorName) {
    if (object == nil || selectorName.length == 0) {
        return nil;
    }
    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector]) {
        return nil;
    }
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    if (signature == nil || signature.numberOfArguments != 2) {
        return nil;
    }
    const char *returnType = signature.methodReturnType;
    if (returnType == NULL || returnType[0] != '@') {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static NSString * _Nullable BrowserBoolGetterDescription(id _Nullable object, NSString *selectorName) {
    if (object == nil || selectorName.length == 0) {
        return nil;
    }
    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector]) {
        return nil;
    }
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    if (signature == nil || signature.numberOfArguments != 2) {
        return nil;
    }
    const char *returnType = signature.methodReturnType;
    if (returnType == NULL || (returnType[0] != 'B' && returnType[0] != 'c')) {
        return nil;
    }
    BOOL value = ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
    return value ? @"YES" : @"NO";
}

static void BrowserConfigurePrivateMediaPreferences(id _Nullable configuration) {
    id preferences = BrowserObjectGetter(configuration, @"preferences");
    if (preferences == nil) {
        return;
    }
    BrowserSetBoolSelector(preferences, @"_setMediaSourceEnabled:", YES);
    BrowserSetBoolSelector(preferences, @"_setManagedMediaSourceEnabled:", YES);
    BrowserSetBoolSelector(preferences, @"_setMediaCapabilityGrantsEnabled:", YES);
    BrowserSetBoolSelector(preferences, @"_setVideoQualityIncludesDisplayCompositingEnabled:", YES);
}

static id _Nullable BrowserResolveContentWorld(NSString * _Nullable worldName) {
    Class worldClass = NSClassFromString(kWKContentWorldClassName);
    if (worldClass == Nil) {
        return nil;
    }
    if (worldName.length == 0) {
        SEL pageWorldSel = NSSelectorFromString(@"pageWorld");
        if ([worldClass respondsToSelector:pageWorldSel]) {
            return ((id (*)(id, SEL))objc_msgSend)((id)worldClass, pageWorldSel);
        }
        return nil;
    }
    SEL namedSel = NSSelectorFromString(@"worldWithName:");
    if ([worldClass respondsToSelector:namedSel]) {
        return ((id (*)(id, SEL, id))objc_msgSend)((id)worldClass, namedSel, worldName);
    }
    return nil;
}

static void BrowserAddUserScriptToController(id _Nullable ucc,
                                             NSString *source,
                                             BOOL mainFrameOnly,
                                             NSString * _Nullable worldName) {
    if (ucc == nil || source.length == 0) {
        return;
    }
    Class scriptClass = NSClassFromString(kWKUserScriptClassName);
    SEL addScriptSel = NSSelectorFromString(@"addUserScript:");
    if (scriptClass == Nil || ![ucc respondsToSelector:addScriptSel]) {
        return;
    }

    id userScript = nil;
    SEL initWithWorldSel = NSSelectorFromString(@"initWithSource:injectionTime:forMainFrameOnly:inContentWorld:");
    id world = BrowserResolveContentWorld(worldName);

    if (world != nil && [scriptClass instancesRespondToSelector:initWithWorldSel]) {
        userScript = ((id (*)(id, SEL))objc_msgSend)((id)scriptClass, @selector(alloc));
        // WKUserScriptInjectionTimeAtDocumentStart == 0
        userScript = ((id (*)(id, SEL, id, NSInteger, BOOL, id))objc_msgSend)(
            userScript, initWithWorldSel, source, 0, mainFrameOnly, world
        );
    } else {
        SEL initBasicSel = NSSelectorFromString(@"initWithSource:injectionTime:forMainFrameOnly:");
        if ([scriptClass instancesRespondToSelector:initBasicSel]) {
            userScript = ((id (*)(id, SEL))objc_msgSend)((id)scriptClass, @selector(alloc));
            userScript = ((id (*)(id, SEL, id, NSInteger, BOOL))objc_msgSend)(
                userScript, initBasicSel, source, 0, mainFrameOnly
            );
        }
    }

    if (userScript != nil) {
        ((void (*)(id, SEL, id))objc_msgSend)(ucc, addScriptSel, userScript);
    }
}

static BOOL BrowserSelectorMatchesMediaFilter(NSString *selectorName) {
    static NSArray<NSString *> *keywords = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keywords = @[
            @"mediasource", @"managedmediasource", @"sourcebuffer", @"media",
            @"video", @"inline", @"autoplay", @"fullscreen", @"pictureinpicture",
            @"airplay", @"webm", @"vp9", @"av1", @"hls", @"mse", @"codec",
        ];
    });

    NSString *lower = selectorName.lowercaseString;
    for (NSString *keyword in keywords) {
        if ([lower containsString:keyword]) {
            return YES;
        }
    }
    return NO;
}

static NSArray<NSString *> *BrowserFilteredSelectorsForClass(Class _Nullable klass) {
    if (klass == Nil) {
        return @[];
    }
    NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
    for (Class c = klass; c != Nil && c != [NSObject class]; c = class_getSuperclass(c)) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(c, &count);
        for (unsigned int i = 0; i < count; i++) {
            NSString *name = NSStringFromSelector(method_getName(methods[i]));
            if (name.length > 0 && BrowserSelectorMatchesMediaFilter(name)) {
                [names addObject:name];
            }
        }
        free(methods);
    }
    return [names.array sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

static NSString * _Nullable BrowserGetterFromSetter(NSString *setterName) {
    if (![setterName hasPrefix:@"set"] || ![setterName hasSuffix:@":"] || setterName.length <= 4) {
        return nil;
    }
    NSString *stem = [setterName substringWithRange:NSMakeRange(3, setterName.length - 4)];
    if (stem.length == 0) {
        return nil;
    }
    NSString *first = [[stem substringToIndex:1] lowercaseString];
    return stem.length == 1 ? first : [first stringByAppendingString:[stem substringFromIndex:1]];
}

#pragma mark - Reply-Capable Script Message Handler

@interface BrowserScriptReplyHandler : NSObject

@property (nonatomic, copy) void (^handler)(id _Nullable body, void (^reply)(id _Nullable result));

- (instancetype)initWithHandler:(void (^)(id _Nullable body, void (^reply)(id _Nullable result)))handler;

@end

@implementation BrowserScriptReplyHandler

- (instancetype)initWithHandler:(void (^)(id _Nullable body, void (^reply)(id _Nullable result)))handler {
    self = [super init];
    if (self) {
        _handler = [handler copy];
    }
    return self;
}

- (void)userContentController:(__unused id)userContentController
      didReceiveScriptMessage:(id)message
                 replyHandler:(void (^)(id _Nullable reply, NSString * _Nullable errorMessage))replyHandler {
    id body = BrowserObjectGetter(message, @"body");
    if (self.handler == nil) {
        if (replyHandler != nil) {
            replyHandler(nil, nil);
        }
        return;
    }
    self.handler(body, ^(id _Nullable result) {
        if (replyHandler != nil) {
            replyHandler(result, nil);
        }
    });
}

@end

#pragma mark - Rule List Store & Cache

static NSMutableDictionary<NSString *, id> *BrowserRuleListCache(void) {
    static NSMutableDictionary<NSString *, id> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    return cache;
}

static id _Nullable BrowserContentRuleListStore(void) {
    static id store = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        BrowserEnsureWebKitLoaded();
        Class storeClass = NSClassFromString(kWKContentRuleListStoreClassName);
        if (storeClass == Nil) {
            return;
        }

        SEL storeWithURLSel = NSSelectorFromString(@"storeWithURL:");
        if ([storeClass respondsToSelector:storeWithURLSel]) {
            NSArray<NSURL *> *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask];
            NSURL *cachesURL = caches.firstObject;
            if (cachesURL != nil) {
                NSURL *compiledURL = [[cachesURL URLByAppendingPathComponent:@"content-blocking" isDirectory:YES]
                                      URLByAppendingPathComponent:@"compiled" isDirectory:YES];
                [NSFileManager.defaultManager createDirectoryAtURL:compiledURL
                                       withIntermediateDirectories:YES
                                                        attributes:nil
                                                             error:nil];
                store = ((id (*)(id, SEL, id))objc_msgSend)((id)storeClass, storeWithURLSel, compiledURL);
            }
        }

        if (store == nil) {
            SEL defaultStoreSel = NSSelectorFromString(@"defaultStore");
            if ([storeClass respondsToSelector:defaultStoreSel]) {
                store = ((id (*)(id, SEL))objc_msgSend)((id)storeClass, defaultStoreSel);
            }
        }
    });
    return store;
}

#pragma mark - BrowserWebKitRuntimeShim

@interface BrowserWebKitRuntimeShim ()

@property (nonatomic, strong, nullable) id runtimeWebView;
@property (nonatomic, strong, nullable) id userContentController;
@property (nonatomic, copy) NSArray<NSString *> *baseUserScripts;
@property (nonatomic, assign) BOOL observingProgress;

@end

@implementation BrowserWebKitRuntimeShim

- (instancetype)initWithFrame:(CGRect)frame
                    userAgent:(nullable NSString *)userAgent
    allowsInlineMediaPlayback:(BOOL)allowsInlineMediaPlayback
                  userScripts:(NSArray<NSString *> *)userScripts {
    self = [super init];
    if (self) {
        BrowserEnsureWebKitLoaded();
        _baseUserScripts = [userScripts copy] ?: @[];

        Class configClass = NSClassFromString(kWKWebViewConfigurationClassName);
        Class webViewClass = NSClassFromString(kWKWebViewClassName);
        Class uccClass = NSClassFromString(kWKUserContentControllerClassName);

        if (configClass != Nil && webViewClass != Nil) {
            id configuration = ((id (*)(id, SEL))objc_msgSend)((id)configClass, @selector(new));
            BrowserSetBoolSelector(configuration, @"setAllowsInlineMediaPlayback:", allowsInlineMediaPlayback);
            BrowserConfigurePrivateMediaPreferences(configuration);

            // Always create and retain the WKUserContentController.
            id ucc = BrowserObjectGetter(configuration, @"userContentController");
            SEL setUCCSel = NSSelectorFromString(@"setUserContentController:");
            if (ucc == nil && uccClass != Nil && [configuration respondsToSelector:setUCCSel]) {
                ucc = ((id (*)(id, SEL))objc_msgSend)((id)uccClass, @selector(new));
                ((void (*)(id, SEL, id))objc_msgSend)(configuration, setUCCSel, ucc);
            }
            _userContentController = ucc;

            for (NSString *source in _baseUserScripts) {
                BrowserAddUserScriptToController(ucc, source, NO, nil);
            }

            id webViewObject = ((id (*)(id, SEL))objc_msgSend)((id)webViewClass, @selector(alloc));
            SEL initSel = NSSelectorFromString(@"initWithFrame:configuration:");
            webViewObject = ((id (*)(id, SEL, CGRect, id))objc_msgSend)(webViewObject, initSel, frame, configuration);

            if (webViewObject != nil) {
                _runtimeWebView = webViewObject;

                SEL navDelegateSel = NSSelectorFromString(@"setNavigationDelegate:");
                if ([webViewObject respondsToSelector:navDelegateSel]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(webViewObject, navDelegateSel, self);
                }
                SEL uiDelegateSel = NSSelectorFromString(@"setUIDelegate:");
                if ([webViewObject respondsToSelector:uiDelegateSel]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(webViewObject, uiDelegateSel, self);
                }

                if ([webViewObject respondsToSelector:NSSelectorFromString(@"estimatedProgress")]) {
                    [webViewObject addObserver:self
                                    forKeyPath:@"estimatedProgress"
                                       options:NSKeyValueObservingOptionNew
                                       context:kBrowserEstimatedProgressKVOContext];
                    _observingProgress = YES;
                }

                if (userAgent.length > 0) {
                    [self setCustomUserAgent:userAgent];
                }
            }
        }
    }
    return self;
}

- (void)dealloc {
    if (self.observingProgress && self.runtimeWebView != nil) {
        @try {
            [self.runtimeWebView removeObserver:self
                                     forKeyPath:@"estimatedProgress"
                                        context:kBrowserEstimatedProgressKVOContext];
        } @catch (__unused NSException *exception) {}
    }

    if (self.userContentController != nil) {
        SEL removeAllHandlersSel = NSSelectorFromString(@"removeAllScriptMessageHandlers");
        if ([self.userContentController respondsToSelector:removeAllHandlersSel]) {
            ((void (*)(id, SEL))objc_msgSend)(self.userContentController, removeAllHandlersSel);
        }
    }

    if (self.runtimeWebView != nil) {
        SEL navDelegateSel = NSSelectorFromString(@"setNavigationDelegate:");
        if ([self.runtimeWebView respondsToSelector:navDelegateSel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(self.runtimeWebView, navDelegateSel, nil);
        }
        SEL uiDelegateSel = NSSelectorFromString(@"setUIDelegate:");
        if ([self.runtimeWebView respondsToSelector:uiDelegateSel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(self.runtimeWebView, uiDelegateSel, nil);
        }
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    if (context == kBrowserEstimatedProgressKVOContext && object == self.runtimeWebView) {
        double progress = self.estimatedProgress;
        [self.delegate runtimeWebViewDidUpdateEstimatedProgress:progress];
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

#pragma mark - Properties

- (UIView *)webView {
    return [self.runtimeWebView isKindOfClass:[UIView class]] ? (UIView *)self.runtimeWebView : nil;
}

- (UIScrollView *)scrollView {
    id value = BrowserObjectGetter(self.runtimeWebView, @"scrollView");
    return [value isKindOfClass:[UIScrollView class]] ? (UIScrollView *)value : nil;
}

- (NSURL *)currentURL {
    id value = BrowserObjectGetter(self.runtimeWebView, @"URL");
    return [value isKindOfClass:[NSURL class]] ? (NSURL *)value : nil;
}

- (NSString *)title {
    id value = BrowserObjectGetter(self.runtimeWebView, @"title");
    return [value isKindOfClass:[NSString class]] ? (NSString *)value : nil;
}

- (BOOL)canGoBack {
    SEL sel = NSSelectorFromString(@"canGoBack");
    if (self.runtimeWebView == nil || ![self.runtimeWebView respondsToSelector:sel]) {
        return NO;
    }
    return ((BOOL (*)(id, SEL))objc_msgSend)(self.runtimeWebView, sel);
}

- (BOOL)canGoForward {
    SEL sel = NSSelectorFromString(@"canGoForward");
    if (self.runtimeWebView == nil || ![self.runtimeWebView respondsToSelector:sel]) {
        return NO;
    }
    return ((BOOL (*)(id, SEL))objc_msgSend)(self.runtimeWebView, sel);
}

- (double)estimatedProgress {
    SEL sel = NSSelectorFromString(@"estimatedProgress");
    if (self.runtimeWebView == nil || ![self.runtimeWebView respondsToSelector:sel]) {
        return 0.0;
    }
    return ((double (*)(id, SEL))objc_msgSend)(self.runtimeWebView, sel);
}

#pragma mark - Navigation & Controls

- (void)loadRequest:(NSURLRequest *)request {
    SEL sel = NSSelectorFromString(@"loadRequest:");
    if (self.runtimeWebView != nil && [self.runtimeWebView respondsToSelector:sel]) {
        ((id (*)(id, SEL, id))objc_msgSend)(self.runtimeWebView, sel, request);
    }
}

- (void)reload {
    SEL sel = NSSelectorFromString(@"reload");
    if (self.runtimeWebView != nil && [self.runtimeWebView respondsToSelector:sel]) {
        ((id (*)(id, SEL))objc_msgSend)(self.runtimeWebView, sel);
    }
}

- (void)stopLoading {
    SEL sel = NSSelectorFromString(@"stopLoading");
    if (self.runtimeWebView != nil && [self.runtimeWebView respondsToSelector:sel]) {
        ((void (*)(id, SEL))objc_msgSend)(self.runtimeWebView, sel);
    }
}

- (void)goBack {
    SEL sel = NSSelectorFromString(@"goBack");
    if (self.runtimeWebView != nil && [self.runtimeWebView respondsToSelector:sel]) {
        ((id (*)(id, SEL))objc_msgSend)(self.runtimeWebView, sel);
    }
}

- (void)goForward {
    SEL sel = NSSelectorFromString(@"goForward");
    if (self.runtimeWebView != nil && [self.runtimeWebView respondsToSelector:sel]) {
        ((id (*)(id, SEL))objc_msgSend)(self.runtimeWebView, sel);
    }
}

- (void)setCustomUserAgent:(nullable NSString *)userAgent {
    SEL sel = NSSelectorFromString(@"setCustomUserAgent:");
    if (self.runtimeWebView != nil && [self.runtimeWebView respondsToSelector:sel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(self.runtimeWebView, sel, userAgent);
    }
}

- (BOOL)setPageZoom:(double)zoom {
    SEL sel = NSSelectorFromString(@"setPageZoom:");
    if (self.runtimeWebView != nil && [self.runtimeWebView respondsToSelector:sel]) {
        ((void (*)(id, SEL, double))objc_msgSend)(self.runtimeWebView, sel, zoom);
        return YES;
    }
    return NO;
}

- (void)pauseAllNativeMediaPlayback {
    if (self.runtimeWebView == nil) {
        return;
    }

    SEL pauseWithHandler = NSSelectorFromString(@"pauseAllMediaPlaybackWithCompletionHandler:");
    if ([self.runtimeWebView respondsToSelector:pauseWithHandler]) {
        ((void (*)(id, SEL, id))objc_msgSend)(self.runtimeWebView, pauseWithHandler, nil);
        return;
    }

    SEL pauseSel = NSSelectorFromString(@"pauseAllMediaPlayback:");
    if ([self.runtimeWebView respondsToSelector:pauseSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(self.runtimeWebView, pauseSel, nil);
        return;
    }

    SEL privatePause = NSSelectorFromString(@"_pauseAllMediaPlayback");
    if ([self.runtimeWebView respondsToSelector:privatePause]) {
        ((void (*)(id, SEL))objc_msgSend)(self.runtimeWebView, privatePause);
    }
}

#pragma mark - Async JavaScript Evaluation

- (void)evaluateJavaScript:(NSString *)script
         completionHandler:(void (^)(NSString * _Nullable result, NSError * _Nullable error))completionHandler {
    if (script.length == 0 || self.runtimeWebView == nil) {
        if (completionHandler != nil) {
            completionHandler(nil, nil);
        }
        return;
    }

    SEL sel = NSSelectorFromString(@"evaluateJavaScript:completionHandler:");
    if (![self.runtimeWebView respondsToSelector:sel]) {
        if (completionHandler != nil) {
            completionHandler(nil, nil);
        }
        return;
    }

    ((void (*)(id, SEL, id, id))objc_msgSend)(self.runtimeWebView, sel, script, ^(id result, NSError *error) {
        if (completionHandler != nil) {
            completionHandler(error == nil ? BrowserStringFromJSResult(result) : nil, error);
        }
    });
}

#pragma mark - Content Blocking (Instance)

- (void)resetContentBlocking {
    if (self.userContentController == nil) {
        return;
    }
    SEL removeScriptsSel = NSSelectorFromString(@"removeAllUserScripts");
    if ([self.userContentController respondsToSelector:removeScriptsSel]) {
        ((void (*)(id, SEL))objc_msgSend)(self.userContentController, removeScriptsSel);
    }
    SEL removeRuleListsSel = NSSelectorFromString(@"removeAllContentRuleLists");
    if ([self.userContentController respondsToSelector:removeRuleListsSel]) {
        ((void (*)(id, SEL))objc_msgSend)(self.userContentController, removeRuleListsSel);
    }
    for (NSString *source in self.baseUserScripts) {
        BrowserAddUserScriptToController(self.userContentController, source, NO, nil);
    }
}

- (void)addUserScript:(NSString *)source
        mainFrameOnly:(BOOL)mainFrameOnly
         contentWorld:(nullable NSString *)worldName {
    BrowserAddUserScriptToController(self.userContentController, source, mainFrameOnly, worldName);
}

- (BOOL)addContentRuleListWithIdentifier:(NSString *)identifier {
    if (self.userContentController == nil || identifier.length == 0) {
        return NO;
    }
    SEL addRuleListSel = NSSelectorFromString(@"addContentRuleList:");
    if (![self.userContentController respondsToSelector:addRuleListSel]) {
        return NO;
    }
    id ruleList = BrowserRuleListCache()[identifier];
    if (ruleList == nil) {
        return NO;
    }
    ((void (*)(id, SEL, id))objc_msgSend)(self.userContentController, addRuleListSel, ruleList);
    return YES;
}

- (BOOL)addMessageHandlerNamed:(NSString *)name
                  contentWorld:(nullable NSString *)worldName
                       handler:(void (^)(id _Nullable body, void (^reply)(id _Nullable result)))handler {
    if (self.userContentController == nil || name.length == 0) {
        return NO;
    }
    SEL addHandlerSel = NSSelectorFromString(@"addScriptMessageHandlerWithReply:contentWorld:name:");
    if (![self.userContentController respondsToSelector:addHandlerSel]) {
        NSLog(@"[ContentBlocking] addScriptMessageHandlerWithReply:contentWorld:name: unavailable");
        return NO;
    }

    id world = BrowserResolveContentWorld(worldName);
    if (world == nil) {
        world = BrowserResolveContentWorld(nil);
    }
    if (world == nil) {
        NSLog(@"[ContentBlocking] WKContentWorld unavailable for message handler %@", name);
        return NO;
    }

    static dispatch_once_t protocolToken;
    dispatch_once(&protocolToken, ^{
        Protocol *p = objc_getProtocol("WKScriptMessageHandlerWithReply");
        if (p != NULL) {
            class_addProtocol([BrowserScriptReplyHandler class], p);
        }
    });

    BrowserScriptReplyHandler *proxy = [[BrowserScriptReplyHandler alloc] initWithHandler:handler];
    ((void (*)(id, SEL, id, id, id))objc_msgSend)(self.userContentController, addHandlerSel, proxy, world, name);
    return YES;
}

#pragma mark - Content Blocking (Class / Store)

+ (NSString *)contentBlockingCapabilityReport {
    BrowserEnsureWebKitLoaded();

    Class storeClass = NSClassFromString(kWKContentRuleListStoreClassName);
    Class listClass = NSClassFromString(kWKContentRuleListClassName);
    Class worldClass = NSClassFromString(kWKContentWorldClassName);
    Class scriptClass = NSClassFromString(kWKUserScriptClassName);
    Class uccClass = NSClassFromString(kWKUserContentControllerClassName);

    id store = BrowserContentRuleListStore();

    NSMutableString *r = [NSMutableString string];
    void (^line)(NSString *, BOOL) = ^(NSString *label, BOOL ok) {
        [r appendFormat:@"%@: %@\n", label, ok ? @"YES" : @"NO"];
    };

    [r appendString:@"Classes:\n"];
    line(@"  WKContentRuleListStore", storeClass != Nil);
    line(@"  WKContentRuleList", listClass != Nil);
    line(@"  WKContentWorld", worldClass != Nil);
    line(@"  WKUserScript", scriptClass != Nil);
    line(@"  WKUserContentController", uccClass != Nil);

    [r appendString:@"\nWKContentRuleListStore:\n"];
    line(@"  +defaultStore", storeClass != Nil && [storeClass respondsToSelector:NSSelectorFromString(@"defaultStore")]);
    line(@"  +storeWithURL:", storeClass != Nil && [storeClass respondsToSelector:NSSelectorFromString(@"storeWithURL:")]);
    line(@"  store instance created", store != nil);
    line(@"  compileContentRuleListForIdentifier:...", store != nil && [store respondsToSelector:NSSelectorFromString(@"compileContentRuleListForIdentifier:encodedContentRuleList:completionHandler:")]);
    line(@"  lookUpContentRuleListForIdentifier:...", store != nil && [store respondsToSelector:NSSelectorFromString(@"lookUpContentRuleListForIdentifier:completionHandler:")]);
    line(@"  removeContentRuleListForIdentifier:...", store != nil && [store respondsToSelector:NSSelectorFromString(@"removeContentRuleListForIdentifier:completionHandler:")]);
    line(@"  getAvailableContentRuleListIdentifiers:", store != nil && [store respondsToSelector:NSSelectorFromString(@"getAvailableContentRuleListIdentifiers:")]);

    [r appendString:@"\nWKUserContentController:\n"];
    line(@"  addContentRuleList:", uccClass != Nil && [uccClass instancesRespondToSelector:NSSelectorFromString(@"addContentRuleList:")]);
    line(@"  removeAllContentRuleLists", uccClass != Nil && [uccClass instancesRespondToSelector:NSSelectorFromString(@"removeAllContentRuleLists")]);
    line(@"  removeAllUserScripts", uccClass != Nil && [uccClass instancesRespondToSelector:NSSelectorFromString(@"removeAllUserScripts")]);
    line(@"  addUserScript:", uccClass != Nil && [uccClass instancesRespondToSelector:NSSelectorFromString(@"addUserScript:")]);
    line(@"  addScriptMessageHandlerWithReply:contentWorld:name:", uccClass != Nil && [uccClass instancesRespondToSelector:NSSelectorFromString(@"addScriptMessageHandlerWithReply:contentWorld:name:")]);
    line(@"  removeScriptMessageHandlerForName:contentWorld:", uccClass != Nil && [uccClass instancesRespondToSelector:NSSelectorFromString(@"removeScriptMessageHandlerForName:contentWorld:")]);
    line(@"  removeAllScriptMessageHandlers", uccClass != Nil && [uccClass instancesRespondToSelector:NSSelectorFromString(@"removeAllScriptMessageHandlers")]);

    [r appendString:@"\nWKContentWorld & WKUserScript:\n"];
    line(@"  +[WKContentWorld pageWorld]", worldClass != Nil && [worldClass respondsToSelector:NSSelectorFromString(@"pageWorld")]);
    line(@"  +[WKContentWorld worldWithName:]", worldClass != Nil && [worldClass respondsToSelector:NSSelectorFromString(@"worldWithName:")]);
    line(@"  WKUserScript 4-arg inContentWorld:", scriptClass != Nil && [scriptClass instancesRespondToSelector:NSSelectorFromString(@"initWithSource:injectionTime:forMainFrameOnly:inContentWorld:")]);
    line(@"  Protocol WKScriptMessageHandlerWithReply", objc_getProtocol("WKScriptMessageHandlerWithReply") != NULL);

    return r;
}

+ (void)compileRuleListWithIdentifier:(NSString *)identifier
                                 json:(NSString *)json
                           completion:(void (^)(BOOL ok, NSString * _Nullable error))completion {
    id store = BrowserContentRuleListStore();
    SEL sel = NSSelectorFromString(@"compileContentRuleListForIdentifier:encodedContentRuleList:completionHandler:");
    if (store == nil || ![store respondsToSelector:sel] || identifier.length == 0 || json.length == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(NO, @"WKContentRuleListStore unavailable");
        });
        return;
    }

    ((void (*)(id, SEL, id, id, id))objc_msgSend)(store, sel, identifier, json, ^(id ruleList, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ruleList != nil && error == nil) {
                BrowserRuleListCache()[identifier] = ruleList;
                completion(YES, nil);
            } else {
                completion(NO, error.localizedDescription ?: @"Unknown compile error");
            }
        });
    });
}

+ (void)ruleListExistsWithIdentifier:(NSString *)identifier
                          completion:(void (^)(BOOL exists))completion {
    id store = BrowserContentRuleListStore();
    SEL sel = NSSelectorFromString(@"lookUpContentRuleListForIdentifier:completionHandler:");
    if (store == nil || ![store respondsToSelector:sel] || identifier.length == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(NO);
        });
        return;
    }

    ((void (*)(id, SEL, id, id))objc_msgSend)(store, sel, identifier, ^(id ruleList, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ruleList != nil && error == nil) {
                BrowserRuleListCache()[identifier] = ruleList;
                completion(YES);
            } else {
                completion(NO);
            }
        });
    });
}

+ (void)removeRuleListWithIdentifier:(NSString *)identifier
                          completion:(void (^ _Nullable)(void))completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (identifier.length > 0) {
            [BrowserRuleListCache() removeObjectForKey:identifier];
        }
    });

    id store = BrowserContentRuleListStore();
    SEL sel = NSSelectorFromString(@"removeContentRuleListForIdentifier:completionHandler:");
    if (store == nil || ![store respondsToSelector:sel] || identifier.length == 0) {
        if (completion != nil) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
        return;
    }

    ((void (*)(id, SEL, id, id))objc_msgSend)(store, sel, identifier, ^(__unused NSError *error) {
        if (completion != nil) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
    });
}

+ (void)availableRuleListIdentifiers:(void (^)(NSArray<NSString *> *identifiers))completion {
    id store = BrowserContentRuleListStore();
    SEL sel = NSSelectorFromString(@"getAvailableContentRuleListIdentifiers:");
    if (store == nil || ![store respondsToSelector:sel]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(@[]);
        });
        return;
    }

    ((void (*)(id, SEL, id))objc_msgSend)(store, sel, ^(NSArray<NSString *> *identifiers) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(identifiers ?: @[]);
        });
    });
}

#pragma mark - Diagnostics

- (NSString *)runtimeMediaPreferenceReport {
    if (self.runtimeWebView == nil) {
        return @"Runtime web view unavailable.";
    }

    NSArray<NSDictionary<NSString *, NSString *> *> *targets = @[
        @{@"label": @"WKWebView", @"path": @""},
        @{@"label": @"Configuration", @"path": @"configuration"},
        @{@"label": @"Configuration.preferences", @"path": @"configuration.preferences"},
        @{@"label": @"Configuration.defaultWebpagePreferences", @"path": @"configuration.defaultWebpagePreferences"},
        @{@"label": @"Configuration.websiteDataStore", @"path": @"configuration.websiteDataStore"},
    ];

    NSMutableString *report = [NSMutableString string];
    for (NSDictionary<NSString *, NSString *> *entry in targets) {
        NSString *label = entry[@"label"];
        NSString *path = entry[@"path"];
        id current = self.runtimeWebView;
        if (path.length > 0) {
            for (NSString *component in [path componentsSeparatedByString:@"."]) {
                current = BrowserObjectGetter(current, component);
                if (current == nil) {
                    break;
                }
            }
        }
        if (current == nil) {
            [report appendFormat:@"[%@] unavailable\n\n", label];
            continue;
        }

        NSArray<NSString *> *selectors = BrowserFilteredSelectorsForClass([current class]);
        [report appendFormat:@"[%@] %@\n", label, NSStringFromClass([current class])];
        for (NSString *selName in selectors) {
            NSString *getter = ([selName hasPrefix:@"set"] && [selName hasSuffix:@":"])
                ? BrowserGetterFromSetter(selName)
                : selName;
            NSString *boolDesc = BrowserBoolGetterDescription(current, getter);
            if (boolDesc != nil) {
                [report appendFormat:@"  %@ = %@\n", getter, boolDesc];
            }
        }
        [report appendString:@"\n"];
    }

    if (report.length > 24000) {
        return [[report substringToIndex:24000] stringByAppendingString:@"\n…"];
    }
    return report;
}

#pragma mark - WKNavigationDelegate & WKUIDelegate Dynamic Callbacks

- (void)webView:(__unused id)webView didStartProvisionalNavigation:(__unused id)navigation {
    [self.delegate runtimeWebViewDidStartNavigation];
}

- (void)webView:(__unused id)webView didFinishNavigation:(__unused id)navigation {
    [self.delegate runtimeWebViewDidFinishNavigation];
}

- (void)webView:(__unused id)webView didFailNavigation:(__unused id)navigation withError:(NSError *)error {
    [self.delegate runtimeWebViewDidFailNavigationWithError:error];
}

- (void)webView:(__unused id)webView didFailProvisionalNavigation:(__unused id)navigation withError:(NSError *)error {
    [self.delegate runtimeWebViewDidFailNavigationWithError:error];
}

- (void)webViewWebContentProcessDidTerminate:(__unused id)webView {
    [self.delegate runtimeWebViewWebContentProcessDidTerminate];
}

- (nullable NSURLRequest *)requestFromAction:(id _Nullable)navigationAction {
    id value = BrowserObjectGetter(navigationAction, @"request");
    return [value isKindOfClass:[NSURLRequest class]] ? (NSURLRequest *)value : nil;
}

- (NSInteger)navigationTypeFromAction:(id _Nullable)navigationAction {
    SEL sel = NSSelectorFromString(@"navigationType");
    if (navigationAction == nil || ![navigationAction respondsToSelector:sel]) {
        return 0;
    }
    return ((NSInteger (*)(id, SEL))objc_msgSend)(navigationAction, sel);
}

- (void)webView:(__unused id)webView
decidePolicyForNavigationAction:(id)navigationAction
decisionHandler:(void (^)(NSInteger policy))decisionHandler {
    NSURLRequest *request = [self requestFromAction:navigationAction];
    NSInteger navType = [self navigationTypeFromAction:navigationAction];
    BOOL isMainFrame = YES;

    id targetFrame = BrowserObjectGetter(navigationAction, @"targetFrame");
    SEL isMainFrameSel = NSSelectorFromString(@"isMainFrame");
    if (targetFrame != nil && [targetFrame respondsToSelector:isMainFrameSel]) {
        isMainFrame = ((BOOL (*)(id, SEL))objc_msgSend)(targetFrame, isMainFrameSel);
    }

    BOOL allow = YES;
    if (self.delegate != nil) {
        allow = [self.delegate runtimeWebViewShouldAllowNavigationRequest:request
                                                           navigationType:navType
                                                              isMainFrame:isMainFrame];
    }
    if (decisionHandler != nil) {
        // WKNavigationActionPolicyAllow == 1, Cancel == 0
        decisionHandler(allow ? 1 : 0);
    }
}

- (nullable id)webView:(__unused id)webView
createWebViewWithConfiguration:(__unused id)configuration
forNavigationAction:(id)navigationAction
windowFeatures:(__unused id)windowFeatures {
    NSURLRequest *request = [self requestFromAction:navigationAction];
    NSInteger navType = [self navigationTypeFromAction:navigationAction];
    [self.delegate runtimeWebViewDidRequestNewTabWithRequest:request navigationType:navType];
    return nil;
}

#pragma mark - Website Data Store & Cookies (Async)

+ (nullable id)defaultWebsiteDataStore {
    BrowserEnsureWebKitLoaded();
    Class storeClass = NSClassFromString(kWKWebsiteDataStoreClassName);
    SEL sel = NSSelectorFromString(@"defaultDataStore");
    if (storeClass == Nil || ![storeClass respondsToSelector:sel]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)((id)storeClass, sel);
}

+ (nullable id)defaultCookieStore {
    return BrowserObjectGetter([self defaultWebsiteDataStore], @"httpCookieStore");
}

+ (NSSet<NSString *> *)allWebsiteDataTypes {
    BrowserEnsureWebKitLoaded();
    Class storeClass = NSClassFromString(kWKWebsiteDataStoreClassName);
    SEL sel = NSSelectorFromString(@"allWebsiteDataTypes");
    if (storeClass == Nil || ![storeClass respondsToSelector:sel]) {
        return [NSSet set];
    }
    id result = ((id (*)(id, SEL))objc_msgSend)((id)storeClass, sel);
    return [result isKindOfClass:[NSSet class]] ? result : [NSSet set];
}

+ (void)getAllCookiesWithCompletion:(void (^)(NSArray<NSHTTPCookie *> *cookies))completion {
    id cookieStore = [self defaultCookieStore];
    SEL sel = NSSelectorFromString(@"getAllCookies:");
    if (cookieStore == nil || ![cookieStore respondsToSelector:sel]) {
        NSArray<NSHTTPCookie *> *fallback = NSHTTPCookieStorage.sharedHTTPCookieStorage.cookies ?: @[];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(fallback);
        });
        return;
    }

    ((void (*)(id, SEL, id))objc_msgSend)(cookieStore, sel, ^(NSArray<NSHTTPCookie *> *cookies) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(cookies ?: @[]);
        });
    });
}

+ (void)setCookies:(NSArray<NSHTTPCookie *> *)cookies completion:(void (^ _Nullable)(void))completion {
    if (cookies.count == 0) {
        if (completion != nil) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
        return;
    }

    id cookieStore = [self defaultCookieStore];
    SEL sel = NSSelectorFromString(@"setCookie:completionHandler:");
    if (cookieStore == nil || ![cookieStore respondsToSelector:sel]) {
        for (NSHTTPCookie *cookie in cookies) {
            [NSHTTPCookieStorage.sharedHTTPCookieStorage setCookie:cookie];
        }
        if (completion != nil) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
        return;
    }

    dispatch_group_t group = dispatch_group_create();
    for (NSHTTPCookie *cookie in cookies) {
        dispatch_group_enter(group);
        ((void (*)(id, SEL, id, id))objc_msgSend)(cookieStore, sel, cookie, ^{
            dispatch_group_leave(group);
        });
    }
    if (completion != nil) {
        dispatch_group_notify(group, dispatch_get_main_queue(), completion);
    }
}

+ (void)removeWebsiteDataTypes:(NSSet<NSString *> *)types completion:(void (^ _Nullable)(void))completion {
    id dataStore = [self defaultWebsiteDataStore];
    SEL sel = NSSelectorFromString(@"removeDataOfTypes:modifiedSince:completionHandler:");
    if (dataStore == nil || ![dataStore respondsToSelector:sel]) {
        if (completion != nil) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
        return;
    }

    NSDate *epoch = [NSDate dateWithTimeIntervalSince1970:0];
    ((void (*)(id, SEL, id, id, id))objc_msgSend)(dataStore, sel, types, epoch, ^{
        if (completion != nil) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
    });
}

+ (void)clearCachedDataWithCompletion:(void (^ _Nullable)(void))completion {
    [NSURLCache.sharedURLCache removeAllCachedResponses];
    NSMutableSet<NSString *> *types = [[self allWebsiteDataTypes] mutableCopy];
    for (NSString *type in types.allObjects) {
        if ([type.lowercaseString containsString:@"cookie"]) {
            [types removeObject:type];
        }
    }
    [self removeWebsiteDataTypes:types completion:completion];
}

+ (void)clearCookiesWithCompletion:(void (^ _Nullable)(void))completion {
    id cookieStore = [self defaultCookieStore];
    SEL getAll = NSSelectorFromString(@"getAllCookies:");
    SEL deleteSel = NSSelectorFromString(@"deleteCookie:completionHandler:");
    if (cookieStore == nil || ![cookieStore respondsToSelector:getAll] || ![cookieStore respondsToSelector:deleteSel]) {
        NSHTTPCookieStorage *storage = NSHTTPCookieStorage.sharedHTTPCookieStorage;
        for (NSHTTPCookie *cookie in storage.cookies) {
            [storage deleteCookie:cookie];
        }
        if (completion != nil) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
        return;
    }

    ((void (*)(id, SEL, id))objc_msgSend)(cookieStore, getAll, ^(NSArray<NSHTTPCookie *> *cookies) {
        if (cookies.count == 0) {
            if (completion != nil) {
                dispatch_async(dispatch_get_main_queue(), completion);
            }
            return;
        }
        dispatch_group_t group = dispatch_group_create();
        for (NSHTTPCookie *cookie in cookies) {
            dispatch_group_enter(group);
            ((void (*)(id, SEL, id, id))objc_msgSend)(cookieStore, deleteSel, cookie, ^{
                dispatch_group_leave(group);
            });
        }
        if (completion != nil) {
            dispatch_group_notify(group, dispatch_get_main_queue(), completion);
        }
    });
}

+ (void)resetWebsiteDataWithCompletion:(void (^ _Nullable)(void))completion {
    [NSURLCache.sharedURLCache removeAllCachedResponses];
    [self removeWebsiteDataTypes:[self allWebsiteDataTypes] completion:completion];
}

@end
