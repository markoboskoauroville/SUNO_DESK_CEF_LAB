// CEFBridge.mm: the ObjC++ side of CEFBridge.h. Compiled with clang++ -fobjc-arc -fno-rtti
// against the CEF binary distribution's include/ and linked with libcef_dll_wrapper.a.
// The main process never links the framework: CefScopedLibraryLoader loads it at run time.

#import "CEFBridge.h"

#include <crt_externs.h>
#include <vector>

#include "include/cef_app.h"
#include "include/cef_application_mac.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_parser.h"
#include "include/cef_version.h"
#include "include/wrapper/cef_library_loader.h"

static BOOL gStarted = NO;
static BOOL gQuitting = NO;
static BOOL gLoopRunning = NO;
static CefScopedLibraryLoader *gLoader = nullptr;
static std::vector<CefRefPtr<CefBrowser>> gBrowsers;   // every live browser (embedded, popups, Chrome windows)
static int gNextMessageId = 1000;

static NSString *NSStr(const CefString &s) {
  std::string u = s.ToString();
  return [[NSString alloc] initWithBytes:u.data() length:u.size() encoding:NSUTF8StringEncoding] ?: @"";
}

static void QuitLoopNow() {
  if (gLoopRunning) {
    gLoopRunning = NO;
    CefQuitMessageLoop();
  }
}

static void BrowserCreated(CefRefPtr<CefBrowser> b) { gBrowsers.push_back(b); }

static void BrowserClosed(CefRefPtr<CefBrowser> b) {
  for (auto it = gBrowsers.begin(); it != gBrowsers.end(); ++it) {
    if ((*it)->IsSame(b)) { gBrowsers.erase(it); break; }
  }
  if (gQuitting && gBrowsers.empty()) QuitLoopNow();
}

// ---------------------------------------------------------------------------------------------
// Main-process CefApp

class MainApp : public CefApp, public CefBrowserProcessHandler {
 public:
  CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override { return this; }
  void OnBeforeCommandLineProcessing(const CefString &process_type,
                                     CefRefPtr<CefCommandLine> cl) override {
    if (!process_type.empty()) return;
    // Cookies are encrypted with a fixed local key instead of a Keychain item: no Keychain
    // prompt after every re-signed version (each release is signed again on the Mac).
    cl->AppendSwitch("use-mock-keychain");
    // No cast discovery: avoids macOS 15's "find devices on your local network" prompt.
    cl->AppendSwitchWithValue("disable-features", "MediaRouter,DialMediaRouteProvider");
  }
 private:
  IMPLEMENT_REFCOUNTING(MainApp);
};

// A client that only counts its browsers (Chrome-style windows, popups of those).
class PlainClient : public CefClient, public CefLifeSpanHandler {
 public:
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  void OnAfterCreated(CefRefPtr<CefBrowser> b) override { BrowserCreated(b); }
  void OnBeforeClose(CefRefPtr<CefBrowser> b) override { BrowserClosed(b); }
 private:
  IMPLEMENT_REFCOUNTING(PlainClient);
};

// ---------------------------------------------------------------------------------------------
// CEFApplication

@interface CEFApplication () <CefAppProtocol> {
  BOOL _handlingSendEvent;
}
@end

@implementation CEFApplication
- (BOOL)isHandlingSendEvent { return _handlingSendEvent; }
- (void)setHandlingSendEvent:(BOOL)v { _handlingSendEvent = v; }
- (void)sendEvent:(NSEvent *)event {
  CefScopedSendingEvent sendingEventScoper;
  [super sendEvent:event];
}
- (void)terminate:(id)sender {
  if (!gStarted || !gLoopRunning) { [super terminate:sender]; return; }
  [CEFRuntime closeAllBrowsersAndQuit];
}
@end

// ---------------------------------------------------------------------------------------------
// CEFWebView private interface used by the client

@interface CEFWebView ()
- (void)_browserCreated:(CefRefPtr<CefBrowser>)browser;
- (void)_browserClosed;
- (void)_title:(NSString *)t;
- (void)_url:(NSString *)u;
- (void)_loading:(BOOL)l back:(BOOL)b forward:(BOOL)f;
- (void)_loadEnd:(int)status;
- (void)_loadError:(NSString *)url code:(int)code text:(NSString *)text;
- (void)_devToolsResult:(int)messageId success:(BOOL)ok data:(NSData *)data;
@end

class WebClient : public CefClient,
                  public CefDisplayHandler,
                  public CefLifeSpanHandler,
                  public CefLoadHandler,
                  public CefDevToolsMessageObserver {
 public:
  explicit WebClient(CEFWebView *view) : view_(view) {}

  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }

  bool IsMine(CefRefPtr<CefBrowser> b) { return browser_ && browser_->IsSame(b); }
  CefRefPtr<CefBrowser> browser() { return browser_; }
  void Detach() { view_ = nil; }

  // Display
  void OnTitleChange(CefRefPtr<CefBrowser> b, const CefString &title) override {
    if (IsMine(b)) [view_ _title:NSStr(title)];
  }
  void OnAddressChange(CefRefPtr<CefBrowser> b, CefRefPtr<CefFrame> f, const CefString &url) override {
    if (IsMine(b) && f->IsMain()) [view_ _url:NSStr(url)];
  }

  // Life span
  void OnAfterCreated(CefRefPtr<CefBrowser> b) override {
    BrowserCreated(b);
    if (!browser_) {
      browser_ = b;
      registration_ = b->GetHost()->AddDevToolsMessageObserver(this);
      [view_ _browserCreated:b];
    }
  }
  bool DoClose(CefRefPtr<CefBrowser> b) override { return false; }
  void OnBeforeClose(CefRefPtr<CefBrowser> b) override {
    if (IsMine(b)) {
      registration_ = nullptr;
      browser_ = nullptr;
      [view_ _browserClosed];
    }
    BrowserClosed(b);
  }

  // Load
  void OnLoadingStateChange(CefRefPtr<CefBrowser> b, bool loading, bool back, bool fwd) override {
    if (IsMine(b)) [view_ _loading:loading back:back forward:fwd];
  }
  void OnLoadEnd(CefRefPtr<CefBrowser> b, CefRefPtr<CefFrame> f, int status) override {
    if (IsMine(b) && f->IsMain()) [view_ _loadEnd:status];
  }
  void OnLoadError(CefRefPtr<CefBrowser> b, CefRefPtr<CefFrame> f, ErrorCode code,
                   const CefString &text, const CefString &url) override {
    if (IsMine(b) && f->IsMain() && code != ERR_ABORTED)
      [view_ _loadError:NSStr(url) code:(int)code text:NSStr(text)];
  }

  // DevTools
  void OnDevToolsMethodResult(CefRefPtr<CefBrowser> b, int message_id, bool success,
                              const void *result, size_t result_size) override {
    NSData *d = result ? [NSData dataWithBytes:result length:result_size] : [NSData data];
    [view_ _devToolsResult:message_id success:success data:d];
  }

 private:
  __weak CEFWebView *view_;
  CefRefPtr<CefBrowser> browser_;
  CefRefPtr<CefRegistration> registration_;
  IMPLEMENT_REFCOUNTING(WebClient);
};

// ---------------------------------------------------------------------------------------------
// CEFRuntime

@implementation CEFRuntime

+ (BOOL)startWithCachePath:(NSString *)cachePath userAgent:(NSString *)userAgent {
  if (gStarted) return YES;
  [CEFApplication sharedApplication];
  gLoader = new CefScopedLibraryLoader();
  if (!gLoader->LoadInMain()) {
    NSLog(@"CEF: framework not found in Contents/Frameworks");
    return NO;
  }
  [[NSFileManager defaultManager] createDirectoryAtPath:cachePath withIntermediateDirectories:YES
                                             attributes:nil error:nil];
  CefMainArgs args(*_NSGetArgc(), *_NSGetArgv());
  CefSettings s;
  s.no_sandbox = true;
  s.persist_session_cookies = true;
  CefString(&s.root_cache_path) = cachePath.UTF8String;
  CefString(&s.cache_path) = [cachePath stringByAppendingPathComponent:@"Default"].UTF8String;
  CefString(&s.log_file) = [cachePath stringByAppendingPathComponent:@"cef.log"].UTF8String;
  s.log_severity = LOGSEVERITY_WARNING;
  if (userAgent.length) CefString(&s.user_agent) = userAgent.UTF8String;
  NSString *lang = NSLocale.preferredLanguages.firstObject ?: @"en-US";
  CefString(&s.accept_language_list) = lang.UTF8String;
  CefRefPtr<MainApp> app(new MainApp());
  if (!CefInitialize(args, s, app.get(), nullptr)) {
    NSLog(@"CEF: CefInitialize failed (another instance on the same profile?)");
    return NO;
  }
  gStarted = YES;
  return YES;
}

+ (void)runMessageLoop {
  if (!gStarted) return;
  gLoopRunning = YES;
  CefRunMessageLoop();
  gLoopRunning = NO;
}

+ (void)quitMessageLoop { QuitLoopNow(); }

+ (void)shutdown {
  if (!gStarted) return;
  gBrowsers.clear();
  CefShutdown();
  gStarted = NO;
  delete gLoader;
  gLoader = nullptr;
}

+ (void)closeAllBrowsersAndQuit {
  gQuitting = YES;
  if (gBrowsers.empty()) { QuitLoopNow(); return; }
  std::vector<CefRefPtr<CefBrowser>> copy = gBrowsers;
  for (auto &b : copy) b->GetHost()->CloseBrowser(false);
  // Safety nets: an unload handler that never answers, or a host window that does not close.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    std::vector<CefRefPtr<CefBrowser>> left = gBrowsers;
    for (auto &b : left) b->GetHost()->CloseBrowser(true);
  });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    QuitLoopNow();
  });
}

+ (void)openChromeStyleWindowWithURL:(NSString *)url {
  if (!gStarted) return;
  CefWindowInfo wi;
  wi.runtime_style = CEF_RUNTIME_STYLE_CHROME;
  CefBrowserSettings bs;
  CefBrowserHost::CreateBrowser(wi, new PlainClient(), url.UTF8String, bs, nullptr, nullptr);
}

+ (BOOL)isStarted { return gStarted; }
+ (NSInteger)browserCount { return (NSInteger)gBrowsers.size(); }
+ (NSString *)versionString {
  return [NSString stringWithFormat:@"CEF %s (Chromium %d.%d.%d.%d)", CEF_VERSION, CHROME_VERSION_MAJOR,
                                    CHROME_VERSION_MINOR, CHROME_VERSION_BUILD, CHROME_VERSION_PATCH];
}
@end

// ---------------------------------------------------------------------------------------------
// CEFWebView

typedef void (^CEFDevToolsDone)(NSString *_Nullable json, NSString *_Nullable error);

@implementation CEFWebView {
  CefRefPtr<WebClient> _client;
  CefRefPtr<CefBrowser> _browser;
  NSString *_pendingURL;
  BOOL _creating;
  NSMutableDictionary<NSNumber *, CEFDevToolsDone> *_pending;   // raw DevTools results
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _client = new WebClient(self);
    _pending = [NSMutableDictionary dictionary];
    self.autoresizesSubviews = YES;
  }
  return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) {
    _client = new WebClient(self);
    _pending = [NSMutableDictionary dictionary];
    self.autoresizesSubviews = YES;
  }
  return self;
}

- (void)dealloc {
  if (_client) _client->Detach();
  if (_browser) _browser->GetHost()->CloseBrowser(true);
}

- (BOOL)isReady { return _browser != nullptr; }

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  [self _createBrowserIfNeeded];
}

- (void)_createBrowserIfNeeded {
  if (_creating || _browser || !self.window || !gStarted) return;
  _creating = YES;
  NSRect b = self.bounds;
  CefWindowInfo wi;
  wi.SetAsChild(CAST_NSVIEW_TO_CEF_WINDOW_HANDLE(self),
                CefRect(0, 0, (int)MAX(1, b.size.width), (int)MAX(1, b.size.height)));
  wi.runtime_style = CEF_RUNTIME_STYLE_ALLOY;   // the only style macOS allows inside a parent NSView
  CefBrowserSettings bs;
  NSString *url = _pendingURL ?: @"about:blank";
  _pendingURL = nil;
  CefBrowserHost::CreateBrowser(wi, _client.get(), url.UTF8String, bs, nullptr, nullptr);
}

- (void)didAddSubview:(NSView *)subview {
  [super didAddSubview:subview];
  subview.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  subview.frame = self.bounds;
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
  for (NSView *v in self.subviews) v.frame = self.bounds;
}

// --- public API

- (void)loadURL:(NSString *)url {
  if (_browser) {
    _browser->GetMainFrame()->LoadURL(url.UTF8String);
  } else {
    _pendingURL = [url copy];
    [self _createBrowserIfNeeded];
  }
}

- (void)goBack { if (_browser) _browser->GoBack(); }
- (void)goForward { if (_browser) _browser->GoForward(); }
- (void)reload { if (_browser) _browser->Reload(); }
- (void)stopLoading { if (_browser) _browser->StopLoad(); }

- (void)showDevTools {
  if (!_browser) return;
  CefWindowInfo wi;
  wi.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
  CefBrowserSettings bs;
  _browser->GetHost()->ShowDevTools(wi, new PlainClient(), bs, CefPoint());
}

- (BOOL)tryClose {
  if (!_browser) return YES;
  BOOL ok = _browser->GetHost()->TryCloseBrowser();
  if (ok) {
    // Let the CEF host view go now, so the browser is destroyed even if the window object lives on.
    NSArray *subs = [self.subviews copy];
    for (NSView *v in subs) [v removeFromSuperview];
  }
  return ok;
}

- (void)devToolsMethod:(NSString *)method paramsJSON:(NSString *)paramsJSON
            completion:(void (^)(NSString *, NSString *))completion {
  if (!_browser) { if (completion) completion(nil, @"browser not ready"); return; }
  CefRefPtr<CefDictionaryValue> params;
  if (paramsJSON.length) {
    CefRefPtr<CefValue> v = CefParseJSON(paramsJSON.UTF8String, JSON_PARSER_RFC);
    if (!v || v->GetType() != VTYPE_DICTIONARY) { if (completion) completion(nil, @"params are not a JSON object"); return; }
    params = v->GetDictionary();
  }
  int mid = ++gNextMessageId;
  CEFDevToolsDone done = completion ? (CEFDevToolsDone)[completion copy] : (CEFDevToolsDone)^(NSString *a, NSString *b) {};
  _pending[@(mid)] = done;
  _browser->GetHost()->ExecuteDevToolsMethod(mid, method.UTF8String, params);
}

- (void)evaluateJavaScript:(NSString *)js completion:(void (^)(NSString *))completion {
  [self evaluateJavaScript:js detailedCompletion:^(NSString *json, NSString *error) { completion(json); }];
}

- (void)evaluateJavaScript:(NSString *)js detailedCompletion:(void (^)(NSString *, NSString *))completion {
  if (!_browser) { completion(nil, @"browser not ready"); return; }
  CefRefPtr<CefDictionaryValue> p = CefDictionaryValue::Create();
  p->SetString("expression", js.UTF8String);
  p->SetBool("returnByValue", true);
  p->SetBool("awaitPromise", true);
  p->SetBool("userGesture", true);
  int mid = ++gNextMessageId;
  void (^done)(NSString *, NSString *) = [completion copy];
  _pending[@(mid)] = ^(NSString *raw, NSString *err) {
    if (!raw) { done(nil, err ?: @"no result"); return; }
    NSDictionary *o = [NSJSONSerialization JSONObjectWithData:[raw dataUsingEncoding:NSUTF8StringEncoding]
                                                      options:0 error:nil];
    if (![o isKindOfClass:NSDictionary.class]) { done(nil, @"unreadable result"); return; }
    NSDictionary *ex = o[@"exceptionDetails"];
    if ([ex isKindOfClass:NSDictionary.class]) {
      NSString *d = ex[@"exception"][@"description"] ?: ex[@"text"] ?: @"exception";
      done(nil, [d description]);
      return;
    }
    NSDictionary *r = o[@"result"];
    id value = r[@"value"];
    if (value) {
      NSData *out = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingFragmentsAllowed error:nil];
      done(out ? [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding] : @"null", nil);
    } else if (r[@"unserializableValue"]) {
      NSData *out = [NSJSONSerialization dataWithJSONObject:[r[@"unserializableValue"] description]
                                                    options:NSJSONWritingFragmentsAllowed error:nil];
      done([[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding], nil);
    } else {
      done(@"null", nil);   // undefined, functions, DOM nodes
    }
  };
  _browser->GetHost()->ExecuteDevToolsMethod(mid, "Runtime.evaluate", p);
}

// --- from the client

- (void)_browserCreated:(CefRefPtr<CefBrowser>)browser {
  _browser = browser;
  _creating = NO;
  for (NSView *v in self.subviews) { v.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; v.frame = self.bounds; }
  if (_pendingURL) { NSString *u = _pendingURL; _pendingURL = nil; [self loadURL:u]; }
}

- (void)_browserClosed {
  _browser = nullptr;
  for (CEFDevToolsDone d in _pending.allValues) d(nil, @"browser closed");
  [_pending removeAllObjects];
}

- (void)_title:(NSString *)t {
  _title = [t copy];
  if ([_delegate respondsToSelector:@selector(cefWebView:didChangeTitle:)]) [_delegate cefWebView:self didChangeTitle:t];
}
- (void)_url:(NSString *)u {
  _currentURL = [u copy];
  if ([_delegate respondsToSelector:@selector(cefWebView:didChangeURL:)]) [_delegate cefWebView:self didChangeURL:u];
}
- (void)_loading:(BOOL)l back:(BOOL)b forward:(BOOL)f {
  _isLoading = l; _canGoBack = b; _canGoForward = f;
  if ([_delegate respondsToSelector:@selector(cefWebViewLoadingStateChanged:)]) [_delegate cefWebViewLoadingStateChanged:self];
}
- (void)_loadEnd:(int)status {
  if ([_delegate respondsToSelector:@selector(cefWebView:didFinishLoadWithStatus:)]) [_delegate cefWebView:self didFinishLoadWithStatus:status];
}
- (void)_loadError:(NSString *)url code:(int)code text:(NSString *)text {
  if ([_delegate respondsToSelector:@selector(cefWebView:didFailLoadURL:code:text:)])
    [_delegate cefWebView:self didFailLoadURL:url code:code text:text];
}
- (void)_devToolsResult:(int)messageId success:(BOOL)ok data:(NSData *)data {
  CEFDevToolsDone d = _pending[@(messageId)];
  if (!d) return;
  [_pending removeObjectForKey:@(messageId)];
  NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
  if (ok) d(s ?: @"{}", nil); else d(nil, s ?: @"DevTools error");
}
@end
