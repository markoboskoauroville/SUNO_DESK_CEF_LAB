// CEFBridge.h: Chromium Embedded Framework (CEF, BSD) for a Swift AppKit app.
// Pure Objective-C header (no C++), so Swift imports it with -import-objc-header.
// Implementation: CEFBridge.mm (ObjC++), linked with libcef_dll_wrapper.a.
//
// Use from Swift (see cef/lab/main.swift):
//   let app = CEFApplication.shared                       // the NSApplication subclass CEF needs
//   CEFRuntime.start(withCachePath: dir, userAgent: nil)  // once, before any CEFWebView
//   app.delegate = myDelegate
//   CEFRuntime.runMessageLoop()                           // instead of app.run(); returns on quit
//   CEFRuntime.shutdown()
// Info.plist: NSPrincipalClass = CEFApplication.

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// NSApplication subclass implementing CEF's CefAppProtocol (sendEvent bookkeeping) and a
/// terminate: that closes every browser first, so cookies and the profile are flushed.
@interface CEFApplication : NSApplication
@end

@interface CEFRuntime : NSObject
/// Loads the framework and calls CefInitialize. cachePath is the persistent profile root
/// (cookies, local storage). userAgent nil = CEF's own Chrome user agent (recommended).
+ (BOOL)startWithCachePath:(NSString *)cachePath userAgent:(nullable NSString *)userAgent;
/// Runs the Cocoa run loop under CEF (CefRunMessageLoop). Blocks until quitMessageLoop.
+ (void)runMessageLoop;
+ (void)quitMessageLoop;
/// CefShutdown. Call after runMessageLoop returns.
+ (void)shutdown;
/// Closes every browser (onunload may run); the loop quits when the last one is gone.
+ (void)closeAllBrowsersAndQuit;
/// Opens a separate CEF window in Chrome style (full Chrome UI layer), sharing the same
/// profile and cookies as every embedded CEFWebView. Used for sign-in fallbacks.
+ (void)openChromeStyleWindowWithURL:(NSString *)url;
@property (class, readonly) BOOL isStarted;
@property (class, readonly) NSInteger browserCount;
@property (class, readonly) NSString *versionString;
@end

@class CEFWebView;

@protocol CEFWebViewDelegate <NSObject>
@optional
- (void)cefWebView:(CEFWebView *)webView didChangeTitle:(NSString *)title;
- (void)cefWebView:(CEFWebView *)webView didChangeURL:(NSString *)url;
- (void)cefWebView:(CEFWebView *)webView didFinishLoadWithStatus:(NSInteger)httpStatus;
- (void)cefWebView:(CEFWebView *)webView didFailLoadURL:(NSString *)url code:(NSInteger)code text:(NSString *)text;
- (void)cefWebViewLoadingStateChanged:(CEFWebView *)webView;
@end

/// An NSView that hosts one CEF browser (Alloy style: on macOS a browser inside a
/// client-provided NSView is always Alloy style). The browser is created when the view
/// first lands in a window; calls made before that are queued (load) or fail (evaluate).
@interface CEFWebView : NSView
@property (nonatomic, weak, nullable) id<CEFWebViewDelegate> delegate;
@property (nonatomic, readonly, copy, nullable) NSString *currentURL;
@property (nonatomic, readonly, copy, nullable) NSString *title;
@property (nonatomic, readonly) BOOL isLoading;
@property (nonatomic, readonly) BOOL canGoBack;
@property (nonatomic, readonly) BOOL canGoForward;
@property (nonatomic, readonly) BOOL isReady;   // browser created

- (void)loadURL:(NSString *)url NS_SWIFT_NAME(load(_:));

/// Runs js in the main frame (DevTools Runtime.evaluate, awaitPromise, returnByValue; no
/// global helper is injected into the page). completion gets JSON.stringify(result), e.g.
/// "{\"a\":1}", "\"text\"", "42", "null"; nil on an exception or if the browser is not ready.
- (void)evaluateJavaScript:(NSString *)js completion:(void (^)(NSString *_Nullable json))completion
    NS_SWIFT_NAME(evaluateJavaScript(_:completion:));
/// Same, with the exception text instead of a bare nil.
- (void)evaluateJavaScript:(NSString *)js
        detailedCompletion:(void (^)(NSString *_Nullable json, NSString *_Nullable error))completion
    NS_SWIFT_NAME(evaluateJavaScript(_:detailedCompletion:));

/// Any DevTools protocol method (e.g. "Input.dispatchMouseEvent" for trusted input).
/// paramsJSON is a JSON object string; completion gets the result object as JSON.
- (void)devToolsMethod:(NSString *)method paramsJSON:(nullable NSString *)paramsJSON
            completion:(nullable void (^)(NSString *_Nullable resultJSON, NSString *_Nullable error))completion;

- (void)goBack;
- (void)goForward;
- (void)reload;
- (void)stopLoading;
- (void)showDevTools;
/// For NSWindowDelegate.windowShouldClose: returns YES when the window may close now;
/// NO means CEF runs onunload and closes the window itself afterwards.
- (BOOL)tryClose;
@end

NS_ASSUME_NONNULL_END
