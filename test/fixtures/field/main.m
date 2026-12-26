// A small app with one text field, or a web page, for test/field-native.test.js. Its window lies far off the
// screen, it is never brought to the front, and it writes down what is selected.
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>

@interface Probe : NSObject <NSTextViewDelegate>
@end
@implementation Probe
- (void)textViewDidChangeSelection:(NSNotification *)note { NSTextView *view = note.object; printf("selected %s\n", [view.string substringWithRange:view.selectedRange].UTF8String); fflush(stdout); }
@end

int main(int argc, const char *argv[]) { @autoreleasepool {
  NSApplication *app = NSApplication.sharedApplication;
  app.activationPolicy = NSApplicationActivationPolicyAccessory;
  NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-20000, -20000, 500, 400) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
  Probe *probe = [Probe new];
  BOOL page = argc > 2 && !strcmp(argv[2], "page");
  BOOL secret = argc > 2 && !strcmp(argv[2], "secret");
  NSString *words = argc > 1 ? @(argv[1]) : @"";
  if (page) { WKWebView *view = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)]; [window.contentView addSubview:view]; [window orderBack:nil]; if ([words hasPrefix:@"http"]) [view loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:words]]]; else [view loadHTMLString:words baseURL:[NSURL URLWithString:@"https://shop.example/a?b=1"]]; }
  else if (secret) { NSSecureTextField *field = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 400, 24)]; field.stringValue = words; [window.contentView addSubview:field]; [window orderBack:nil]; [window makeFirstResponder:field]; }
  else { NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)]; view.string = words; view.delegate = probe; [window.contentView addSubview:view]; [window orderBack:nil]; [window makeFirstResponder:view]; }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ exit(0); });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{ printf("ready\n"); fflush(stdout); });
  [app run];
} }
