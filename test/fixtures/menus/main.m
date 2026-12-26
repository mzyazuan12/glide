// A small app with a big menu bar, for test/menus-native.test.js. Its window lies far off the
// screen, it is never brought to the front, and it writes down what was chosen.
#import <AppKit/AppKit.h>

@interface Probe : NSObject <NSMenuItemValidation>
@property(strong) NSWindow *window;
@property BOOL sidebar;
@end
@implementation Probe
- (void)say:(NSString *)text { printf("%s\n", text.UTF8String); fflush(stdout); }
- (void)choose:(NSMenuItem *)item { [self say:[@"chose " stringByAppendingString:item.title]]; }
- (void)tick:(NSMenuItem *)item { item.state = item.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn; [self say:[NSString stringWithFormat:@"%@ %@", item.title, item.state ? @"on" : @"off"]]; }
- (void)toggleSidebar:(id)sender { self.sidebar = !self.sidebar; [self say:self.sidebar ? @"sidebar on" : @"sidebar off"]; }
- (void)dialog:(NSMenuItem *)item { [self choose:item]; [NSThread sleepForTimeInterval:0.8]; } // as long as a dialog is open
- (void)openRecentThing:(id)sender { [self say:@"recent"]; }
- (void)goToHistoryItem:(id)sender { [self say:@"history"]; }
- (BOOL)validateMenuItem:(NSMenuItem *)item {
  if (item.action == @selector(toggleSidebar:)) item.title = self.sidebar ? @"Hide Sidebar" : @"Show Sidebar";
  return ![item.title isEqual:@"Paste Style"];
}
@end

static Probe *probe;
static NSMenu *menu(NSMenu *in, NSString *title) {
  NSMenuItem *item = [in addItemWithTitle:title action:nil keyEquivalent:@""];
  return item.submenu = [[NSMenu alloc] initWithTitle:title];
}
static NSMenuItem *add(NSMenu *in, NSString *title, SEL action, NSString *key) {
  NSMenuItem *item = [in addItemWithTitle:title action:action keyEquivalent:key];
  item.target = probe;
  return item;
}

int main(int argc, const char *argv[]) { @autoreleasepool {
  int many = argc > 1 ? atoi(argv[1]) : 34;
  NSApplication *app = NSApplication.sharedApplication;
  app.activationPolicy = NSApplicationActivationPolicyAccessory;
  probe = [Probe new];
  NSMenu *bar = app.mainMenu = [NSMenu new], *own = menu(bar, @"Probe"), *file = menu(bar, @"File"), *edit = menu(bar, @"Edit"), *view = menu(bar, @"View"), *history = menu(bar, @"History"), *big = menu(bar, @"Big"), *window = menu(bar, @"Window");
  [own addItemWithTitle:@"Quit Probe" action:@selector(terminate:) keyEquivalent:@"q"];
  add(file, @"New Folder", @selector(choose:), @"N");
  NSMenu *recent = menu(file, @"Open Recent");
  for (int index = 0; index < 5; index += 1) add(recent, [NSString stringWithFormat:@"secret %d.txt", index], @selector(openRecentThing:), @"");
  add(file, @"Export as PDF…", @selector(dialog:), @"");
  [file addItem:NSMenuItem.separatorItem];
  add(file, @"Move to Trash", @selector(choose:), @"");
  add(edit, @"Find Next", @selector(choose:), @"g");
  add(edit, @"Paste Style", @selector(choose:), @"");
  add(view, @"Show Sidebar", @selector(toggleSidebar:), @"s").keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagControl;
  add(view, @"Word Wrap", @selector(tick:), @"");
  add(view, @"Seitenleiste einblenden", @selector(choose:), @"");
  for (int index = 0; index < 5; index += 1) add(history, [NSString stringWithFormat:@"secret page %d", index], @selector(goToHistoryItem:), @"");
  add(history, @"Clear History…", @selector(dialog:), @"");
  for (int group = 0; group < 30; group += 1) {
    NSMenu *one = menu(big, [NSString stringWithFormat:@"Group %d", group]);
    for (int index = 0; index < many; index += 1) add(one, [NSString stringWithFormat:@"Command %d of %d", index, group], @selector(choose:), @"");
  }
  app.windowsMenu = window;
  probe.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-20000, -20000, 500, 400) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
  probe.window.title = @"secret window";
  [probe.window orderBack:nil];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ exit(0); });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{ [probe say:@"ready"]; });
  [app run];
} }
