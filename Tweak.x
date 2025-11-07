#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

static NSString *getRedirectedCookiePath() {
    NSString *cookiePath = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Cookies"];
    
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:cookiePath]) {
        NSError *error = nil;
        [fm createDirectoryAtPath:cookiePath withIntermediateDirectories:YES attributes:nil error:&error];
    }
    
    return cookiePath;
}

static NSString *getCookieFilePath() {
    NSString *cookiesDir = getRedirectedCookiePath();
    return [cookiesDir stringByAppendingPathComponent:@"Cookies.plist"];
}

// Serialize cookies to disk as a plist (binary cookie format requires system APIs)
static void saveCookiesToDisk(NSArray<NSHTTPCookie *> *cookies) {
    NSMutableDictionary *cookieDict = [NSMutableDictionary dictionary];
    
    for (NSHTTPCookie *cookie in cookies) {
        // Create unique key: domain|path|name
        NSString *key = [NSString stringWithFormat:@"%@|%@|%@", cookie.domain, cookie.path, cookie.name];
        cookieDict[key] = cookie.properties;
    }
    
    NSString *cookiePath = getCookieFilePath();
    [cookieDict writeToFile:cookiePath atomically:YES];
}

// ====================
// Cookie Store Observer
// ====================

@interface LiveContainerCookieObserver : NSObject <WKHTTPCookieStoreObserver>
@property (nonatomic, weak) WKHTTPCookieStore *cookieStore;
@end

@implementation LiveContainerCookieObserver

// Called automatically whenever cookies in the store change
- (void)cookiesDidChangeInCookieStore:(WKHTTPCookieStore *)cookieStore {
    [cookieStore getAllCookies:^(NSArray<NSHTTPCookie *> *cookies) {
        saveCookiesToDisk(cookies);
    }];
}

@end

static LiveContainerCookieObserver *globalObserver = nil;

// ====================
// Hook WKHTTPCookieStore to monitor observer registration
// ====================

@interface WKHTTPCookieStore (LiveContainerHook)
- (void)lc_addObserver:(id<WKHTTPCookieStoreObserver>)observer;
@end

@implementation WKHTTPCookieStore (LiveContainerHook)

- (void)lc_addObserver:(id<WKHTTPCookieStoreObserver>)observer {
    [self lc_addObserver:observer];
}

@end

// ====================
// Hook WKWebView to inject our observer
// ====================

@interface WKWebView (LiveContainerHook)
- (instancetype)lc_initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration;
@end

@implementation WKWebView (LiveContainerHook)

- (instancetype)lc_initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
    // Call original initializer
    WKWebView *webView = [self lc_initWithFrame:frame configuration:configuration];
    
    if (webView) {
        // Get the cookie store from the web view's configuration
        WKHTTPCookieStore *cookieStore = webView.configuration.websiteDataStore.httpCookieStore;
        
        // Create global observer once
        if (!globalObserver) {
            globalObserver = [[LiveContainerCookieObserver alloc] init];
        }
        
        globalObserver.cookieStore = cookieStore;
        [cookieStore addObserver:globalObserver];
        
        // Restore previously saved cookies into the web view
        NSString *cookiePath = getCookieFilePath();
        NSDictionary *savedCookies = [NSDictionary dictionaryWithContentsOfFile:cookiePath];
        
        if (savedCookies && savedCookies.count > 0) {
            dispatch_group_t group = dispatch_group_create();
            
            for (NSDictionary *cookieProps in [savedCookies allValues]) {
                NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:cookieProps];
                if (cookie) {
                    dispatch_group_enter(group);
                    [cookieStore setCookie:cookie completionHandler:^{
                        dispatch_group_leave(group);
                    }];
                }
            }
            
            dispatch_group_notify(group, dispatch_get_main_queue(), ^{
                // All cookies restored
            });
        }
    }
    
    return webView;
}

@end

// ====================
// Method swizzling helper
// ====================

static void swizzleMethod(Class class, SEL originalSelector, SEL swizzledSelector) {
    Method originalMethod = class_getInstanceMethod(class, originalSelector);
    Method swizzledMethod = class_getInstanceMethod(class, swizzledSelector);
    
    if (!originalMethod || !swizzledMethod) {
        return;
    }
    
    BOOL didAddMethod = class_addMethod(class,
                                       originalSelector,
                                       method_getImplementation(swizzledMethod),
                                       method_getTypeEncoding(swizzledMethod));
    
    if (didAddMethod) {
        class_replaceMethod(class,
                          swizzledSelector,
                          method_getImplementation(originalMethod),
                          method_getTypeEncoding(originalMethod));
    } else {
        method_exchangeImplementations(originalMethod, swizzledMethod);
    }
}

// ====================
// Initialization
// ====================

__attribute__((constructor))
static void initialize() {
    @autoreleasepool {
        // Swizzle WKWebView initialization to inject our observer
        swizzleMethod([WKWebView class], 
                     @selector(initWithFrame:configuration:), 
                     @selector(lc_initWithFrame:configuration:));
        
        // Swizzle addObserver to monitor when observers are added
        swizzleMethod([WKHTTPCookieStore class],
                     @selector(addObserver:),
                     @selector(lc_addObserver:));
    }
}