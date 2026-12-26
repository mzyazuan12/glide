// livedesk: the native half of Glide
//
// One long-lived process for Glide's live control loop (src/loop.js):
//   * frames out: ScreenCaptureKit streams every display (or one). The newest
//     picture of each display is kept and composited into one picture: the
//     main display large (by default the one under the pointer), the others
//     as thumbnails in a column on the right. A composite whose content
//     changed (or a heartbeat) is written as a JPEG to a small ring of files
//     and announced on stdout with its layout, so the newest picture is
//     always ready without a capture round trip;
//   * input in: one JSON request per stdin line, executed in order the moment
//     it arrives (the agent streams commands while the model is still
//     writing);
//   * ink: click-through overlay windows, one per display, that screen
//     capture does not see (drawings, the agent cursor, review prompts);
//   * the user wins: real mouse/keyboard input (anything without Glide's
//     synthetic tag) cancels queued input, releases every held key and
//     button, and is reported; Escape twice within a second asks to stop.
//
// stdin (one JSON object per line). Points are global desktop points
// (CGDisplayBounds space, origin top-left of the main display).
//   {"op":"start","fps":12,"maxEdge":1280,"quality":0.55,"display":0,
//    "displays":"all"|"one","agentCursor":false,"cursorColor":"#ffd60a",
//    "dir":"/tmp/x","heartbeatMs":1000,"excludePids":[1,2],"textDelayUs":250}
//      displays "all" (default): every display in one composite; display N
//      pins N as the main display. "one": only display N (0 = under the
//      pointer), as before. QA only: "debugExtraDisplays":1..3 adds fake
//      thumbnails that mirror the first display.
//   {"op":"arm","on":true}            report and pre-empt on user input
//   {"op":"cancel"}                   drop queued input now, release holds
//   {"id":"5","op":"focusDisplay","displayId":1}   pin the main display (0 = follow the pointer)
//   input queue, in order:
//   {"id":"7","op":"move","x":..,"y":..,"ms":0}
//   {"id":"8","op":"moveRel","dx":..,"dy":..}           raw deltas (games)
//   {"id":"9","op":"down"|"up","button":"left|right|middle"}
//   {"id":"10","op":"click","button":"left","count":1}
//   {"id":"11","op":"scroll","dy":-300,"dx":0}           pixels
//   {"id":"12","op":"key","key":"t","mods":"cmd"}        tap a chord
//   {"id":"13","op":"keydown"|"keyup","key":"w"}
//   {"id":"14","op":"text","text":"hello"}
//   {"id":"15","op":"sleep","ms":120}
//   {"id":"16","op":"release"}
//   {"id":"17","op":"review","x":..,"y":..,"ms":3000,"label":"Glide will click Send"}
//      shows a ring, the label and a countdown; Tab = go now, Escape = stop.
//      "approve":true goes on only with Tab; no answer is "not_approved".
//   {"id":"17b","op":"paste","text":"..","html":".."}
//      pastes through the clipboard, waits until the app has read it, then
//      puts the user's clipboard back; "paste_unread" when it never did.
//   {"id":"17c","op":"symbolic","name":"mission_control"}
//      presses the shortcut the user has set for that system action.
//   immediate (not queued behind input):
//   {"id":"18","op":"axAt","x":..,"y":..}               accessibility element at a point
//   {"op":"draw","id":"a","shape":"label","x":..,"y":..,"text":"..","color":"red","size":15,"rid":"19"}
//   {"op":"draw","id":"b","shape":"line"|"arrow","x1":..,"y1":..,"x2":..,"y2":..,"color":..,"width":4}
//   {"op":"draw","id":"c","shape":"circle","cx":..,"cy":..,"r":..,"color":..,"width":4,"fill":true|"#rrggbbaa"}
//   {"op":"draw","id":"d","shape":"rect","x1":..,"y1":..,"x2":..,"y2":..,"color":..,"width":4,"fill":..}
//   {"op":"draw","id":"e","shape":"polyline","points":[[x,y],...],"color":..,"width":4,"smooth":bool,"drawMs":400}
//   {"op":"draw","id":"f","shape":"arc","cx":..,"cy":..,"r":..,"start":0,"end":90}   degrees, clockwise from the right
//   {"op":"draw","id":"g","shape":"platter","x1":..,"y1":..,"x2":..,"y2":..,"radius":14,"tint":"#.."}
//      label also takes "plain":true (no card behind it), "weight":"regular", and [[sf:name]] for a system symbol.
//   {"op":"draw","id":"h","shape":"mark","x1":..,"y1":..,"x2":..,"y2":..}   the outline around a thing pointed at
//      label (not plain) is a glass note; "number":2 puts a numbered disc on it, "maxWidth":320 wraps it.
//   {"id":"20","op":"words","x":..,"y":..,"w":..,"h":..,"find":"Save"}   the lines written there, and
//      where the wanted words are in them
//   {"id":"21","op":"fly","x":..,"y":..,"ms":400}      only the drawn pointer goes there, in an arc
//   {"id":"22","op":"window","place":"left"}         the front window: left, right, top, bottom, the
//      quarters and thirds, full, center, minimize, close, fullscreen, or "x":..,"y":..,"w":..,"h":..
//   start also takes "tellCursor":true: the pointer is not drawn here but sent as
//      {"ev":"cursor","x":..,"y":..} for the app that draws it.
//   {"id":"23","op":"menu","do":"list"}              every command in the front app's menu bar, without opening
//      it: "items":[{"t":title,"u":index of the menu it is in,"i":identifier,"c":key,"m":modifiers,"k":key code,
//      "off":1,"x":"✓","s":1}]. What is known comes at once ("cached":true); "fresh":true reads it again.
//   {"id":"24","op":"menu","do":"press","path":["File","Export as PDF…"],"i":"..","want":true}   presses one;
//      with "want" only when its tick is not that way yet. "do":"where" only looks. "pid":.. for tests.
//   {"id":"24","op":"app","do":"list"}               the open apps, the front one first: "apps":[{"name","kind":"music"}]
//   {"id":"24","op":"clipboard"}                      what was copied: "count" goes up with every copy, "text" (the first
//      200000 characters of it), "length" of the whole text, "types"
//   {"id":"25","op":"space","to":3}                  goes to that desktop
//      symbolic and space take "tell":true: they say what they would press and press nothing.
// Run as "livedesk warm" once after a build so the careful text reader is ready,
// as "livedesk access" to print what macOS allows, and as "livedesk menus" for tests: only the
// menu bar and what the system shortcuts are, without any way to press a key.
//   {"op":"erase","id":"a","rid":"20"}                  omit id: erase everything
//      draw/erase: `id` names the drawing; they answer only when `rid` is given.
//   {"id":"21","op":"inkState"}                         overlay diagnostics (QA: "debugCursor":[x,y])
//   {"op":"cursorAngle","deg":-20}                      tilts the agent cursor
//   {"id":"22","op":"tree","max":220,"ms":700}          text and controls of the front window, with frames
//   {"id":"23","op":"focus"}                            front app, focused element, the window's default button
//   {"id":"24","op":"zoom","x":..,"y":..,"w":..,"h":..,"maxEdge":1400}   sharp picture of one area -> path, and the colour most of it has
//   {"id":"25","op":"record","path":"x.mp4","audio":false,"mic":false}   movie of the main display (macOS 15)
//   {"id":"26","op":"recordStop"}
//   {"id":"27","op":"captureKeys","on":true}            the user's typing comes here as {"ev":"typed"} instead of
//                                                       reaching the front app (their words go to your own field)
//   {"id":"28","op":"activateLast"}                     brings back the last front app that is not ours
// stdout (one JSON object per line):
//   {"ev":"ready","pid":..,"accessibility":0|1}
//   {"ev":"started","display":{id,x,y,w,h,scale},"picture":{"w":..,"h":..},"fps":..,
//    "mode":"all"|"one","displays":[{id,x,y,w,h,scale}],"main":id,"layout":[...],"selfExcluded":bool}
//   {"ev":"frame","seq":n,"path":"...","t":s,"w":..,"h":..,"change":f,"spot":{x,y,w,h,pixels}|null,"cursor":{x,y},"main":id,
//    "layout":[{"displayId":..,"kind":"main"|"thumb","rect":{x,y,w,h},"bounds":{x,y,w,h},"stale":bool,"pointer":bool}]}
//      rect: picture pixels; bounds: desktop points (CGDisplayBounds).
//   {"ev":"user","kind":"mouse|click|key|scroll","t":s,"own":bool}      own: a key typed into our own window
//   {"ev":"typed","text":"a","key":"return|delete|..."|null,"mods":"cmd"}
//   {"ev":"audio","pcm":base64,"t":s}
//   {"ev":"displays","count":n}                         a display came, went or changed
//   {"ev":"escape2","t":s}
//   {"id":"7","ok":true,"t":s} | {"id":"7","ok":false,"code":"...","error":"..."}
//      review: {"ok":true,"result":"continue"|"elapsed"} | {"ok":false,"code":"review_cancelled"|"cancelled"}
//      axAt: {"ok":true,"element":{role,subrole,title,description,value,help,frame,appName,bundleId,pid}}
//      draw: {"id":rid,"ok":true,"drawId":"a","visible":bool,"drawings":n}
//   {"ev":"error","code":"...","error":"..."}


#import <dlfcn.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <Carbon/Carbon.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <Vision/Vision.h>
#import <stdatomic.h>
#include <math.h>
#include <pthread.h>
#include <signal.h>
#include <stdlib.h>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>

#import <Carbon/Carbon.h>

// ---------------------------------------------------------------- key table
// Named keys, plus single characters looked up in the current keyboard
// layout (UCKeyTranslate), so "z" is the Z key on AZERTY as well.

static NSDictionary<NSString *, NSNumber *> *namedKeyCodes(void) {
  static NSDictionary *table;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    table = @{
      @"return": @36, @"enter": @36, @"tab": @48, @"space": @49, @"delete": @51, @"backspace": @51,
      @"escape": @53, @"esc": @53, @"command": @55, @"cmd": @55, @"shift": @56, @"capslock": @57,
      @"option": @58, @"alt": @58, @"control": @59, @"ctrl": @59, @"right_shift": @60,
      @"right_option": @61, @"right_control": @62, @"fn": @63,
      @"f1": @122, @"f2": @120, @"f3": @99, @"f4": @118, @"f5": @96, @"f6": @97, @"f7": @98, @"f8": @100,
      @"f9": @101, @"f10": @109, @"f11": @103, @"f12": @111, @"f13": @105, @"f14": @107, @"f15": @113,
      @"home": @115, @"page_up": @116, @"forward_delete": @117, @"end": @119, @"page_down": @121,
      @"left": @123, @"right": @124, @"down": @125, @"up": @126,
    };
  });
  return table;
}

static BOOL layoutKeyCode(NSString *character, CGKeyCode *out) {
  TISInputSourceRef source = TISCopyCurrentKeyboardLayoutInputSource();
  if (!source) return NO;
  CFDataRef data = (CFDataRef)TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData);
  BOOL found = NO;
  if (data) {
    const UCKeyboardLayout *layout = (const UCKeyboardLayout *)CFDataGetBytePtr(data);
    for (UInt32 shift = 0; shift <= 1 && !found; shift += 1) {
      for (CGKeyCode code = 0; code < 128 && !found; code += 1) {
        UInt32 dead = 0;
        UniChar chars[4];
        UniCharCount length = 0;
        if (UCKeyTranslate(layout, code, kUCKeyActionDown, shift ? (shiftKey >> 8) : 0, LMGetKbdType(),
                           kUCKeyTranslateNoDeadKeysBit, &dead, 4, &length, chars) == noErr && length == 1
            && [[NSString stringWithCharacters:chars length:1] isEqualToString:character]) {
          *out = code;
          found = YES;
        }
      }
    }
  }
  CFRelease(source);
  return found;
}

static CGKeyCode liveKeyCodeForName(NSString *key, CGEventFlags flags, BOOL *known) {
  (void)flags;
  NSString *name = key.lowercaseString;
  if ([key isEqualToString:@" "]) name = @"space";
  NSNumber *named = namedKeyCodes()[name];
  if (named) { if (known) *known = YES; return (CGKeyCode)named.unsignedShortValue; }
  CGKeyCode code = 0;
  if (name.length == 1 && layoutKeyCode(name, &code)) { if (known) *known = YES; return code; }
  if (known) *known = NO;
  return 0;
}

// Flags a physical keyboard reports with these keys.
static CGEventFlags liveHardwareFlagsForKeyCode(CGKeyCode code) {
  if (code >= 123 && code <= 126) return kCGEventFlagMaskNumericPad | kCGEventFlagMaskSecondaryFn;
  switch (code) {
    case 114: case 115: case 116: case 117: case 119: case 121: case 122: case 120: case 99: case 118:
    case 96: case 97: case 98: case 100: case 101: case 109: case 103: case 111: case 105: case 107: case 113:
      return kCGEventFlagMaskSecondaryFn;
    default:
      return 0;
  }
}

static const int64_t kLiveSyntheticTag = 0x474C4944; // "GLID"
static const int kThumbW = 48;
static const int kThumbH = 27;
static const double kStripFraction = 0.18;   // thumbnail column, share of picture width
static const double kThumbPad = 6;
static const NSUInteger kInkMaxDrawings = 200;
static const double kCursorFadeAfter = 1.5;

// ---------------------------------------------------------------- output

static dispatch_queue_t gOutQueue;

static NSSet<NSString *> *gPrivateBundles; // apps the user keeps private, by bundle id
static BOOL isPrivatePid(pid_t pid);
static void privateReply(id requestId, pid_t pid);
static pid_t axFrontPid(void);
static pid_t pidUnder(CGPoint at);
static double liveNow(void) {
  struct timespec ts;
  clock_gettime(CLOCK_UPTIME_RAW, &ts);
  return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

static void liveEmit(NSDictionary *payload) {
  NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
  if (!data) return;
  dispatch_async(gOutQueue, ^{
    fwrite(data.bytes, 1, data.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
  });
}

static void liveReply(id requestId, BOOL ok, NSString *code, NSString *error, NSDictionary *extra) {
  if (!requestId) return;
  NSMutableDictionary *payload = [@{ @"id": requestId, @"ok": @(ok), @"t": @(liveNow()) } mutableCopy];
  if (code) payload[@"code"] = code;
  if (error) payload[@"error"] = error;
  if (extra) [payload addEntriesFromDictionary:extra];
  liveEmit(payload);
}

static NSDictionary *rectJSON(CGRect rect) {
  return @{ @"x": @(rect.origin.x), @"y": @(rect.origin.y), @"w": @(rect.size.width), @"h": @(rect.size.height) };
}

// ---------------------------------------------------------------- input state

static dispatch_queue_t gInputQueue;
// What a command uses, and what the user's own input therefore stops: moving
// the mouse stops pointer work and clicks, typing stops keys and clicks, a
// click or scroll stops everything.
enum { kUsesPointer = 1, kUsesClick = 2, kUsesKeyboard = 4 };
static _Atomic(uint32_t) gBusyWith = 0;
static atomic_int gHeldKeyCount = 0;
static atomic_int gOwnFront = 0;           // 1 while one of our own windows has the keyboard
static _Atomic(int32_t) gLastFrontPid = 0; // the last front app that is not ours
static NSSet<NSNumber *> *gOwnPids;
static atomic_bool gCaptureKeys = false;   // the user's typing goes to your own field
static atomic_ullong gGeneration = 0;      // bumped by cancel / user input
static atomic_bool gArmed = false;
static double gLastUserReport = 0;
static double gLastEscape = 0;
static double gUserMoveAccum = 0;
static double gUserMoveStart = 0;
static _Atomic(uint32_t) gFocusDisplay = 0;  // pinned main display, 0 = follow the pointer
static atomic_int gReviewState = 0;          // 0 none, 1 pending, 2 Tab (go), 3 Escape (stop)
static _Atomic(double) gLastAgentActionAt = 0;

// Touched only on gInputQueue.
static uint32_t gHeldButtons = 0;          // bit 0 left, 1 right, 2 middle
static CGEventFlags gHeldFlags = 0;
static NSMutableSet<NSNumber *> *gHeldKeys;
static useconds_t gTextDelayUs = 250;
static CGEventSourceRef gSource = NULL;

// Ink overlay (defined below).
static void inkCursorTouch(CGPoint point, BOOL press);
static void inkCursorHideForUser(void);
static void inkShowReview(CGPoint point, double ms, NSDictionary *card, BOOL approve, unsigned long long token);
static void inkClearReview(unsigned long long token);
static void reviewTapEnable(BOOL on);

static void livePost(CGEventRef event) {
  if (!event) return;
  CGEventSetIntegerValueField(event, kCGEventSourceUserData, kLiveSyntheticTag);
  CGEventPost(kCGHIDEventTap, event);
}

static CGPoint liveCursor(void) {
  CGEventRef probe = CGEventCreate(NULL);
  CGPoint point = probe ? CGEventGetLocation(probe) : CGPointZero;
  if (probe) CFRelease(probe);
  return point;
}

static int buttonIndex(NSString *name) {
  NSString *value = [name isKindOfClass:[NSString class]] ? name.lowercaseString : @"left";
  if ([value isEqualToString:@"right"]) return 1;
  if ([value isEqualToString:@"middle"]) return 2;
  return 0;
}

static CGMouseButton cgButton(int index) {
  return index == 1 ? kCGMouseButtonRight : index == 2 ? kCGMouseButtonCenter : kCGMouseButtonLeft;
}

static CGEventType moveTypeForHeld(void) {
  if (gHeldButtons & 1) return kCGEventLeftMouseDragged;
  if (gHeldButtons & 2) return kCGEventRightMouseDragged;
  if (gHeldButtons & 4) return kCGEventOtherMouseDragged;
  return kCGEventMouseMoved;
}

static CGMouseButton buttonForHeld(void) {
  if (gHeldButtons & 1) return kCGMouseButtonLeft;
  if (gHeldButtons & 2) return kCGMouseButtonRight;
  if (gHeldButtons & 4) return kCGMouseButtonCenter;
  return kCGMouseButtonLeft;
}

static BOOL pointOnSomeDisplay(CGPoint point) {
  uint32_t count = 0;
  CGDirectDisplayID ids[16];
  if (CGGetDisplaysWithPoint(point, 16, ids, &count) != kCGErrorSuccess) return NO;
  return count > 0;
}

static CGDirectDisplayID displayUnderPointer(void) {
  uint32_t count = 0;
  CGDirectDisplayID ids[4];
  if (CGGetDisplaysWithPoint(liveCursor(), 4, ids, &count) == kCGErrorSuccess && count) return ids[0];
  return 0;
}

static void postMoveTo(CGPoint to, CGPoint from) {
  CGEventRef event = CGEventCreateMouseEvent(gSource, moveTypeForHeld(), to, buttonForHeld());
  if (!event) return;
  CGEventSetIntegerValueField(event, kCGMouseEventDeltaX, (int64_t)llround(to.x - from.x));
  CGEventSetIntegerValueField(event, kCGMouseEventDeltaY, (int64_t)llround(to.y - from.y));
  if (gHeldFlags) CGEventSetFlags(event, gHeldFlags);
  livePost(event);
  CFRelease(event);
  inkCursorTouch(to, NO);
}

// Smoothstep path at ~120 Hz; stops at once when the generation changes.
static BOOL liveMove(CGPoint target, double ms, unsigned long long generation) {
  CGPoint start = liveCursor();
  if (ms <= 0.5) {
    postMoveTo(target, start);
    return YES;
  }
  int steps = (int)fmax(2, fmin(600, ceil(ms / 8.0)));
  double stepUs = ms * 1000.0 / steps;
  CGPoint previous = start;
  for (int index = 1; index <= steps; index += 1) {
    if (atomic_load(&gGeneration) != generation) return NO;
    double u = (double)index / steps;
    double e = u * u * (3 - 2 * u);
    CGPoint next = CGPointMake(start.x + (target.x - start.x) * e, start.y + (target.y - start.y) * e);
    postMoveTo(next, previous);
    previous = next;
    usleep((useconds_t)stepUs);
  }
  return YES;
}

static void postButton(int index, BOOL down, int clickState) {
  CGPoint at = liveCursor();
  CGEventType type;
  if (index == 1) type = down ? kCGEventRightMouseDown : kCGEventRightMouseUp;
  else if (index == 2) type = down ? kCGEventOtherMouseDown : kCGEventOtherMouseUp;
  else type = down ? kCGEventLeftMouseDown : kCGEventLeftMouseUp;
  CGEventRef event = CGEventCreateMouseEvent(gSource, type, at, cgButton(index));
  if (!event) return;
  CGEventSetIntegerValueField(event, kCGMouseEventClickState, clickState);
  if (gHeldFlags) CGEventSetFlags(event, gHeldFlags);
  livePost(event);
  CFRelease(event);
  if (down) gHeldButtons |= (1u << index);
  else gHeldButtons &= ~(1u << index);
}

static CGEventFlags modifierFlagForCode(CGKeyCode code) {
  switch (code) {
    case 56: case 60: return kCGEventFlagMaskShift;
    case 59: case 62: return kCGEventFlagMaskControl;
    case 58: case 61: return kCGEventFlagMaskAlternate;
    case 55: case 54: return kCGEventFlagMaskCommand;
    case 63: return kCGEventFlagMaskSecondaryFn;
    default: return 0;
  }
}

static CGEventFlags flagsForCSV(NSString *csv) {
  CGEventFlags flags = 0;
  for (NSString *raw in [csv.lowercaseString componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",+ "]]) {
    if ([raw isEqualToString:@"cmd"] || [raw isEqualToString:@"command"]) flags |= kCGEventFlagMaskCommand;
    else if ([raw isEqualToString:@"ctrl"] || [raw isEqualToString:@"control"]) flags |= kCGEventFlagMaskControl;
    else if ([raw isEqualToString:@"alt"] || [raw isEqualToString:@"opt"] || [raw isEqualToString:@"option"]) flags |= kCGEventFlagMaskAlternate;
    else if ([raw isEqualToString:@"shift"]) flags |= kCGEventFlagMaskShift;
    else if ([raw isEqualToString:@"fn"]) flags |= kCGEventFlagMaskSecondaryFn;
  }
  return flags;
}

static void postKeyEvent(CGKeyCode code, BOOL down, CGEventFlags flags) {
  CGEventRef event = CGEventCreateKeyboardEvent(gSource, code, down);
  if (!event) return;
  CGEventSetFlags(event, flags | liveHardwareFlagsForKeyCode(code) | kCGEventFlagMaskNonCoalesced);
  livePost(event);
  CFRelease(event);
}

static const struct { CGEventFlags flag; CGKeyCode code; } kLiveModifiers[] = {
  { kCGEventFlagMaskControl, 59 }, { kCGEventFlagMaskAlternate, 58 },
  { kCGEventFlagMaskShift, 56 }, { kCGEventFlagMaskCommand, 55 },
};

// A chord the way a keyboard sends it: modifiers down, key, modifiers up.
static BOOL liveTapKey(NSString *key, NSString *mods, NSString **error) {
  CGEventFlags extra = flagsForCSV(mods ?: @"");
  BOOL known = NO;
  CGKeyCode code = liveKeyCodeForName(key, extra, &known);
  if (!known) { if (error) *error = [NSString stringWithFormat:@"Unknown key \"%@\". Use text for literal characters.", key]; return NO; }
  CGEventFlags flags = gHeldFlags;
  size_t count = sizeof(kLiveModifiers) / sizeof(kLiveModifiers[0]);
  for (size_t index = 0; index < count; index += 1) {
    if ((extra & kLiveModifiers[index].flag) && !(flags & kLiveModifiers[index].flag)) {
      flags |= kLiveModifiers[index].flag;
      postKeyEvent(kLiveModifiers[index].code, YES, flags);
    }
  }
  flags |= (extra & kCGEventFlagMaskSecondaryFn);
  postKeyEvent(code, YES, flags);
  usleep(gTextDelayUs ? gTextDelayUs : 1);
  postKeyEvent(code, NO, flags);
  for (size_t index = count; index-- > 0;) {
    if ((extra & kLiveModifiers[index].flag) && !(gHeldFlags & kLiveModifiers[index].flag)) {
      flags &= ~kLiveModifiers[index].flag;
      postKeyEvent(kLiveModifiers[index].code, NO, flags);
    }
  }
  return YES;
}

static BOOL liveKeyHold(NSString *key, BOOL down, NSString **error) {
  BOOL known = NO;
  CGKeyCode code = liveKeyCodeForName(key, 0, &known);
  if (!known) { if (error) *error = [NSString stringWithFormat:@"Unknown key \"%@\".", key]; return NO; }
  CGEventFlags modifier = modifierFlagForCode(code);
  if (down) {
    if (modifier) gHeldFlags |= modifier;
    postKeyEvent(code, YES, gHeldFlags);
    [gHeldKeys addObject:@(code)];
    atomic_store(&gHeldKeyCount, (int)gHeldKeys.count);
  } else {
    if (modifier) gHeldFlags &= ~modifier;
    postKeyEvent(code, NO, gHeldFlags);
    [gHeldKeys removeObject:@(code)];
    atomic_store(&gHeldKeyCount, (int)gHeldKeys.count);
  }
  return YES;
}

static void liveReleaseAll(void) {
  for (int index = 0; index < 3; index += 1) {
    if (gHeldButtons & (1u << index)) postButton(index, NO, 1);
  }
  gHeldButtons = 0;
  for (NSNumber *code in [gHeldKeys copy]) {
    CGKeyCode value = (CGKeyCode)code.unsignedShortValue;
    CGEventFlags modifier = modifierFlagForCode(value);
    if (modifier) gHeldFlags &= ~modifier;
    postKeyEvent(value, NO, gHeldFlags);
  }
  [gHeldKeys removeAllObjects];
  atomic_store(&gHeldKeyCount, 0);
  gHeldFlags = 0;
}

static BOOL liveTypeText(NSString *text, unsigned long long generation) {
  __block BOOL completed = YES;
  [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                           options:NSStringEnumerationByComposedCharacterSequences
                        usingBlock:^(NSString *piece, NSRange range, NSRange enclosing, BOOL *stop) {
    if (atomic_load(&gGeneration) != generation) { completed = NO; *stop = YES; return; }
    if ([piece isEqualToString:@"\n"] || [piece isEqualToString:@"\r"]) {
      postKeyEvent(36, YES, gHeldFlags); usleep(gTextDelayUs); postKeyEvent(36, NO, gHeldFlags);
    } else if ([piece isEqualToString:@"\t"]) {
      postKeyEvent(48, YES, gHeldFlags); usleep(gTextDelayUs); postKeyEvent(48, NO, gHeldFlags);
    } else {
      UniChar chars[16];
      NSUInteger length = MIN(piece.length, (NSUInteger)16);
      [piece getCharacters:chars range:NSMakeRange(0, length)];
      CGEventRef down = CGEventCreateKeyboardEvent(gSource, 0, true);
      CGEventRef up = CGEventCreateKeyboardEvent(gSource, 0, false);
      if (down && up) {
        CGEventKeyboardSetUnicodeString(down, length, chars);
        CGEventKeyboardSetUnicodeString(up, length, chars);
        CGEventSetFlags(down, kCGEventFlagMaskNonCoalesced);
        CGEventSetFlags(up, kCGEventFlagMaskNonCoalesced);
        livePost(down);
        usleep(gTextDelayUs);
        livePost(up);
      }
      if (down) CFRelease(down);
      if (up) CFRelease(up);
    }
    usleep(gTextDelayUs);
  }];
  return completed;
}

static double numberField(NSDictionary *request, NSString *key, double fallback) {
  id value = request[key];
  if ([value isKindOfClass:[NSNumber class]]) {
    double number = [value doubleValue];
    return isfinite(number) ? number : fallback;
  }
  return fallback;
}

static NSString *cardWords(NSDictionary *request, NSString *key, NSUInteger most) {
  NSString *words = [request[key] isKindOfClass:[NSString class]] ? [request[key] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @"";
  return words.length > most ? [[words substringToIndex:most - 1] stringByAppendingString:@"\u2026"] : words;
}

// Shows the card and waits for Tab (go), Escape (stop), a click on one of its two
// buttons, the time limit, or other user input (takeover). Runs on the input queue,
// so later input waits for it.
static void liveReview(NSDictionary *request, unsigned long long generation) {
  id requestId = request[@"id"];
  CGPoint point = CGPointMake(numberField(request, @"x", NAN), numberField(request, @"y", NAN));
  if (!isfinite(point.x) || !isfinite(point.y) || !pointOnSomeDisplay(point)) {
    liveReply(requestId, NO, @"off_display", @"Review point is outside every display.", nil);
    return;
  }
  // approve: only a yes goes on; no answer means no.
  BOOL approve = [request[@"approve"] isEqual:@YES];
  double ms = fmax(500, fmin(120000, numberField(request, @"ms", 2000)));
  NSDictionary *card = @{ @"label": cardWords(request, @"label", 120), @"note": cardWords(request, @"note", 240), @"text": cardWords(request, @"text", 400), @"aim": @([request[@"aim"] isEqual:@YES]) };
  static unsigned long long serial = 0;
  unsigned long long token = ++serial;
  double started = liveNow(), until = started + ms / 1000.0;
  atomic_store(&gReviewState, 1);
  reviewTapEnable(YES);
  inkShowReview(point, ms, card, approve, token);
  BOOL interrupted = NO;
  while (atomic_load(&gReviewState) == 1) {
    if (atomic_load(&gGeneration) != generation) { interrupted = YES; break; }
    if (liveNow() >= until) break;
    usleep(4000);
  }
  int outcome = atomic_exchange(&gReviewState, 0);
  inkClearReview(token);
  reviewTapEnable(NO);
  NSMutableDictionary *waited = [@{ @"waitedMs": @(llround((liveNow() - started) * 1000.0)) } mutableCopy];
  // A card that asks moves the pointer, and so does the user on their way to it.
  if (approve) { CGPoint at = liveCursor(); waited[@"pointer"] = @{ @"x": @(at.x), @"y": @(at.y) }; }
  if (outcome == 3) {
    liveReply(requestId, NO, @"review_cancelled", @"The user pressed Escape: do not do this.", waited);
  } else if (outcome == 2) {
    NSMutableDictionary *extra = [waited mutableCopy]; extra[@"result"] = @"continue";
    liveReply(requestId, YES, nil, nil, extra);
  } else if (interrupted) {
    liveReply(requestId, NO, @"cancelled", @"The user took over during the review.", waited);
  } else if (approve) {
    liveReply(requestId, NO, @"not_approved", @"The user did not allow this.", waited);
  } else {
    NSMutableDictionary *extra = [waited mutableCopy]; extra[@"result"] = @"elapsed";
    liveReply(requestId, YES, nil, nil, extra);
  }
}

static void runInput(NSDictionary *request, unsigned long long generation);
static BOOL activateLastFront(double waitSeconds);
static void livePaste(NSDictionary *request, unsigned long long generation);
static void liveSymbolic(NSDictionary *request);
static void goToSpace(NSDictionary *request, unsigned long long generation);

static void executeInput(NSDictionary *request, unsigned long long generation) {
  static NSDictionary<NSString *, NSNumber *> *uses;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    uses = @{ @"move": @(kUsesPointer), @"moveRel": @(kUsesPointer), @"scroll": @(kUsesPointer),
              @"down": @(kUsesClick), @"up": @(kUsesClick), @"click": @(kUsesClick), @"review": @(kUsesClick),
              @"key": @(kUsesKeyboard), @"keydown": @(kUsesKeyboard), @"keyup": @(kUsesKeyboard), @"text": @(kUsesKeyboard),
              @"paste": @(kUsesKeyboard), @"symbolic": @(kUsesKeyboard), @"space": @(kUsesKeyboard) };
  });
  uint32_t busy = [request[@"op"] isKindOfClass:[NSString class]] ? uses[request[@"op"]].unsignedIntValue : 0;
  // While the user decides about something, their own mouse and keys are theirs.
  if ([request[@"op"] isEqual:@"review"] && [request[@"approve"] isEqual:@YES]) busy = 0;
  atomic_store(&gBusyWith, busy);
  // Our own window must never get keys meant for the user's app.
  if ((busy & kUsesKeyboard) && atomic_load(&gOwnFront)) activateLastFront(0.5);
  runInput(request, generation);
  atomic_store(&gBusyWith, 0);
}

static void runInput(NSDictionary *request, unsigned long long generation) {
  id requestId = request[@"id"];
  NSString *op = request[@"op"];
  if (atomic_load(&gGeneration) != generation) {
    liveReply(requestId, NO, @"cancelled", @"Cancelled by user input or stop.", nil);
    return;
  }
  atomic_store(&gLastAgentActionAt, liveNow());
  NSString *error = nil;
  if ([op isEqualToString:@"move"]) {
    CGPoint target = CGPointMake(numberField(request, @"x", NAN), numberField(request, @"y", NAN));
    if (!isfinite(target.x) || !isfinite(target.y) || !pointOnSomeDisplay(target)) {
      liveReply(requestId, NO, @"off_display", @"Move target is outside every display.", nil);
      return;
    }
    BOOL done = liveMove(target, fmin(5000, fmax(0, numberField(request, @"ms", 0))), generation);
    liveReply(requestId, done, done ? nil : @"cancelled", done ? nil : @"Interrupted.", nil);
    return;
  }
  if ([op isEqualToString:@"moveRel"]) {
    double dx = numberField(request, @"dx", 0), dy = numberField(request, @"dy", 0);
    if (fabs(dx) > 4000 || fabs(dy) > 4000) { liveReply(requestId, NO, @"too_large", @"Relative move is too large. Use smaller steps.", nil); return; }
    CGPoint from = liveCursor();
    CGPoint to = CGPointMake(from.x + dx, from.y + dy);
    CGPoint landed = pointOnSomeDisplay(to) ? to : from;
    CGEventRef event = CGEventCreateMouseEvent(gSource, moveTypeForHeld(), landed, buttonForHeld());
    if (event) {
      CGEventSetIntegerValueField(event, kCGMouseEventDeltaX, (int64_t)llround(dx));
      CGEventSetIntegerValueField(event, kCGMouseEventDeltaY, (int64_t)llround(dy));
      if (gHeldFlags) CGEventSetFlags(event, gHeldFlags);
      livePost(event);
      CFRelease(event);
      inkCursorTouch(landed, NO);
    }
    liveReply(requestId, YES, nil, nil, nil);
    return;
  }
  if ([op isEqualToString:@"down"] || [op isEqualToString:@"up"]) {
    int index = buttonIndex(request[@"button"]);
    BOOL down = [op isEqualToString:@"down"];
    if (down && (gHeldButtons & (1u << index))) { liveReply(requestId, NO, @"held", @"That mouse button is already held. Use up or release first.", nil); return; }
    if (!down && !(gHeldButtons & (1u << index))) { liveReply(requestId, NO, @"not_held", @"That mouse button is not held.", nil); return; }
    postButton(index, down, 1);
    inkCursorTouch(liveCursor(), down);
    liveReply(requestId, YES, nil, nil, nil);
    return;
  }
  // Whatever a model writes, nothing is typed or clicked in a private app.
  if (gPrivateBundles.count) {
    BOOL keys = [@[ @"key", @"keydown", @"text", @"paste", @"window" ] containsObject:op], mouse = [@[ @"click", @"down", @"scroll" ] containsObject:op];
    pid_t owner = keys || mouse ? axFrontPid() : 0;
    if (!isPrivatePid(owner) && mouse) owner = pidUnder(isfinite(numberField(request, @"x", NAN)) && isfinite(numberField(request, @"y", NAN)) ? CGPointMake(numberField(request, @"x", 0), numberField(request, @"y", 0)) : liveCursor());
    if (isPrivatePid(owner)) { privateReply(request[@"id"], owner); return; }
  }
  if ([op isEqualToString:@"click"]) {
    // Do not post a click if the cursor moved during the accessibility check.
    if (request[@"expectedX"] && request[@"expectedY"]) {
      CGPoint at = liveCursor();
      if (hypot(at.x - [request[@"expectedX"] doubleValue], at.y - [request[@"expectedY"] doubleValue]) > 2) {
        liveReply(requestId, NO, @"target_moved", @"The pointer moved. No click was sent. Locate the control again.", nil);
        return;
      }
    }
    int index = buttonIndex(request[@"button"]);
    int count = (int)fmax(1, fmin(3, numberField(request, @"count", 1)));
    if (gHeldButtons & (1u << index)) { liveReply(requestId, NO, @"held", @"Release the held button before clicking it.", nil); return; }
    for (int click = 1; click <= count; click += 1) {
      inkCursorTouch(liveCursor(), YES);
      postButton(index, YES, click);
      usleep(12000);
      postButton(index, NO, click);
      if (click < count) usleep(40000);
    }
    liveReply(requestId, YES, nil, nil, nil);
    return;
  }
  if ([op isEqualToString:@"scroll"]) {
    double dy = numberField(request, @"dy", 0), dx = numberField(request, @"dx", 0);
    double remainingY = dy, remainingX = dx;
    while ((fabs(remainingY) >= 1 || fabs(remainingX) >= 1) && atomic_load(&gGeneration) == generation) {
      double stepY = fmax(-200, fmin(200, remainingY));
      double stepX = fmax(-200, fmin(200, remainingX));
      CGEventRef event = CGEventCreateScrollWheelEvent2(gSource, kCGScrollEventUnitPixel, 2, (int32_t)llround(stepY), (int32_t)llround(stepX), 0);
      if (event) { livePost(event); CFRelease(event); }
      remainingY -= stepY;
      remainingX -= stepX;
      usleep(8000);
    }
    liveReply(requestId, YES, nil, nil, nil);
    return;
  }
  if ([op isEqualToString:@"key"]) {
    NSString *key = request[@"key"];
    if (![key isKindOfClass:[NSString class]] || !key.length) { liveReply(requestId, NO, @"usage", @"key needs a key name.", nil); return; }
    BOOL ok = liveTapKey(key, [request[@"mods"] isKindOfClass:[NSString class]] ? request[@"mods"] : @"", &error);
    liveReply(requestId, ok, ok ? nil : @"unknown_key", error, nil);
    return;
  }
  if ([op isEqualToString:@"keydown"] || [op isEqualToString:@"keyup"]) {
    NSString *key = request[@"key"];
    if (![key isKindOfClass:[NSString class]] || !key.length) { liveReply(requestId, NO, @"usage", @"Needs a key name.", nil); return; }
    BOOL ok = liveKeyHold(key, [op isEqualToString:@"keydown"], &error);
    liveReply(requestId, ok, ok ? nil : @"unknown_key", error, nil);
    return;
  }
  if ([op isEqualToString:@"text"]) {
    NSString *text = request[@"text"];
    if (![text isKindOfClass:[NSString class]]) { liveReply(requestId, NO, @"usage", @"text needs a string.", nil); return; }
    if (gHeldFlags) { liveReply(requestId, NO, @"held", @"Release held modifiers before text.", nil); return; }
    BOOL done = liveTypeText(text, generation);
    liveReply(requestId, done, done ? nil : @"cancelled", done ? nil : @"Interrupted while typing.", nil);
    return;
  }
  if ([op isEqualToString:@"sleep"]) {
    double ms = fmin(10000, fmax(0, numberField(request, @"ms", 0)));
    double until = liveNow() + ms / 1000.0;
    while (liveNow() < until && atomic_load(&gGeneration) == generation) usleep(2000);
    BOOL done = atomic_load(&gGeneration) == generation;
    liveReply(requestId, done, done ? nil : @"cancelled", done ? nil : @"Interrupted.", nil);
    return;
  }
  if ([op isEqualToString:@"release"]) {
    liveReleaseAll();
    liveReply(requestId, YES, nil, nil, nil);
    return;
  }
  if ([op isEqualToString:@"review"]) {
    liveReview(request, generation);
    return;
  }
  if ([op isEqualToString:@"paste"]) { livePaste(request, generation); return; }
  if ([op isEqualToString:@"symbolic"]) { liveSymbolic(request); return; }
  if ([op isEqualToString:@"space"]) { goToSpace(request, generation); return; }
  liveReply(requestId, NO, @"unknown_op", [NSString stringWithFormat:@"Unknown op %@.", op], nil);
}

static void liveCancel(void) {
  atomic_fetch_add(&gGeneration, 1);
  dispatch_async(gInputQueue, ^{ liveReleaseAll(); });
}

// ---------------------------------------------------------------- user watch

static CFMachPortRef gTap = NULL;
static CFMachPortRef gReviewTap = NULL;   // active tap: swallows Tab/Escape during a review
static uint32_t gSwallowedKeys = 0;       // main thread; bit 0 Tab, bit 1 Escape
static CGRect gAllowRect, gDenyRect;      // main thread; the card's two buttons, in desktop points
static CGRect gCardRect;                  // main thread; the whole card
static BOOL gPressTaken = NO;             // main thread; a press on the card waits for its release

static void noteUser(NSString *kind) {
  if (!atomic_load(&gArmed)) return;
  double now = liveNow();
  // Only what the user's input collides with stops here; the caller decides
  // about the next command that would collide.
  uint32_t busy = atomic_load(&gBusyWith);
  BOOL own = NO, meets = YES;
  if ([kind isEqualToString:@"mouse"]) meets = (busy & (kUsesPointer | kUsesClick)) || gHeldButtons;
  else if ([kind isEqualToString:@"key"]) {
    own = atomic_load(&gOwnFront) || atomic_load(&gCaptureKeys); // a message to the agent
    meets = !own && ((busy & (kUsesKeyboard | kUsesClick)) || atomic_load(&gHeldKeyCount) > 0);
  }
  if (meets) {
    atomic_fetch_add(&gGeneration, 1);
    dispatch_async(gInputQueue, ^{ liveReleaseAll(); });
  }
  if (now - gLastUserReport < 0.2) return;
  gLastUserReport = now;
  liveEmit(@{ @"ev": @"user", @"kind": kind, @"t": @(now), @"own": @(own) });
}

static void userActivity(NSString *kind) {
  inkCursorHideForUser();
  noteUser(kind);
}

// A key that answers the pending review: Tab goes on, Escape stops. Returns
// YES when the key belongs to the review, so it is not a takeover. Main thread.
static BOOL reviewClaimsKey(CGEventRef event, CGKeyCode code, double now) {
  if (atomic_load(&gReviewState) == 0) return NO;
  if (code == 48) {
    CGEventFlags flags = CGEventGetFlags(event);
    if (flags & (kCGEventFlagMaskCommand | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate)) return NO;
    int expected = 1;
    atomic_compare_exchange_strong(&gReviewState, &expected, 2);
    return YES;
  }
  if (code == 53) {
    int expected = 1;
    if (atomic_compare_exchange_strong(&gReviewState, &expected, 3)) gLastEscape = now;
    return YES;
  }
  return NO;
}

// Typing meant for your own field: the key is taken here and sent to the
// caller, so the user can write to the agent while it works in another app.
// Returns YES when the key was taken. Main thread.
static NSMutableSet<NSNumber *> *gTakenKeys; // down, waiting for their key-up

static BOOL captureTakesKey(CGEventRef event, CGEventType type, CGKeyCode code) {
  if (!gTakenKeys) gTakenKeys = [NSMutableSet set];
  if (type == kCGEventKeyUp) {
    if (![gTakenKeys containsObject:@(code)]) return NO;
    [gTakenKeys removeObject:@(code)];
    return YES;
  }
  if (type != kCGEventKeyDown || !atomic_load(&gCaptureKeys)) return NO;
  static NSDictionary<NSNumber *, NSString *> *names;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    names = @{ @36: @"return", @76: @"return", @51: @"delete", @117: @"forward_delete", @53: @"escape", @48: @"tab",
               @123: @"left", @124: @"right", @125: @"down", @126: @"up", @115: @"home", @119: @"end" };
  });
  CGEventFlags flags = CGEventGetFlags(event);
  BOOL command = (flags & kCGEventFlagMaskCommand) != 0, control = (flags & kCGEventFlagMaskControl) != 0;
  UniChar chars[8];
  UniCharCount length = 0;
  CGEventKeyboardGetUnicodeString(event, 8, &length, chars);
  NSString *text = length ? [NSString stringWithCharacters:chars length:length] : @"";
  NSString *name = names[@(code)];
  if (control) return NO;
  if (command) {
    // Editing the line only; every other shortcut (switching apps, the stop
    // shortcut) keeps working.
    NSString *letter = text.lowercaseString;
    if ([letter isEqualToString:@"a"] || [letter isEqualToString:@"v"]) name = letter;
    else if (![name isEqualToString:@"delete"] && ![name isEqualToString:@"left"] && ![name isEqualToString:@"right"]) return NO;
    text = @"";
  }
  if (name && !command) text = @"";
  if (!name && (!text.length || [text characterAtIndex:0] < 0x20 || ([text characterAtIndex:0] >= 0xF700 && [text characterAtIndex:0] <= 0xF8FF))) return NO;
  [gTakenKeys addObject:@(code)];
  NSString *mods = command ? @"cmd" : (flags & kCGEventFlagMaskAlternate) && name ? @"alt" : @"";
  liveEmit(@{ @"ev": @"typed", @"text": text, @"key": name ?: (id)NSNull.null, @"mods": mods, @"t": @(liveNow()) });
  return YES;
}

static BOOL reviewTapNeeded(void) {
  return atomic_load(&gReviewState) != 0 || gSwallowedKeys || gPressTaken || atomic_load(&gCaptureKeys) || gTakenKeys.count;
}

// Keeps the review's Tab/Escape (and their key-ups and repeats) from
// reaching the front app, and takes the user's typing while your own field
// asks for it. Enabled only while one of the two is on.
static CGEventRef reviewTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *info) {
  (void)proxy; (void)info;
  if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
    if (gReviewTap && reviewTapNeeded()) CGEventTapEnable(gReviewTap, true);
    return event;
  }
  if (CGEventGetIntegerValueField(event, kCGEventSourceUserData) == kLiveSyntheticTag) return event;
  if (type == kCGEventLeftMouseDown) {
    CGPoint at = CGEventGetLocation(event);
    BOOL allow = CGRectContainsPoint(gAllowRect, at), deny = CGRectContainsPoint(gDenyRect, at);
    if (allow || deny) {
      int expected = 1;
      if (!atomic_compare_exchange_strong(&gReviewState, &expected, allow ? 2 : 3)) return event;
    } else if (!CGRectContainsPoint(gCardRect, at)) return event;
    // Beside the buttons a click decides nothing, and nothing under the card gets it.
    gPressTaken = YES;
    return NULL;
  }
  if (type == kCGEventLeftMouseUp) {
    if (!gPressTaken) return event;
    gPressTaken = NO;
    if (!reviewTapNeeded() && gReviewTap) CGEventTapEnable(gReviewTap, false);
    return NULL;
  }
  CGKeyCode code = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
  uint32_t bit = code == 48 ? 1u : code == 53 ? 2u : 0u;
  BOOL reviewing = bit && (atomic_load(&gReviewState) != 0 || (gSwallowedKeys & bit));
  if (!reviewing && captureTakesKey(event, type, code)) {
    if (!reviewTapNeeded() && gReviewTap) CGEventTapEnable(gReviewTap, false);
    return NULL;
  }
  if (!bit) return event;
  if (type == kCGEventKeyDown) {
    if (gSwallowedKeys & bit) return NULL;  // auto-repeat of a key the review took
    if (reviewClaimsKey(event, code, liveNow())) { gSwallowedKeys |= bit; return NULL; }
    return event;
  }
  if (type == kCGEventKeyUp && (gSwallowedKeys & bit)) {
    gSwallowedKeys &= ~bit;
    if (!reviewTapNeeded() && gReviewTap) CGEventTapEnable(gReviewTap, false);
    return NULL;
  }
  return event;
}

static void hiddenKeysSync(void);

static void reviewTapEnable(BOOL on) {
  dispatch_async(dispatch_get_main_queue(), ^{
    hiddenKeysSync();
    if (!gReviewTap) return;
    if (on) CGEventTapEnable(gReviewTap, true);
    else if (!reviewTapNeeded()) CGEventTapEnable(gReviewTap, false);
  });
}

// An input method (Japanese, Chinese…) composes inside the focused field, so
// single keys taken here would not become its words.
static void captureKeys(id requestId, BOOL on) {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (on) {
      TISInputSourceRef source = TISCopyCurrentKeyboardInputSource();
      CFStringRef kind = source ? TISGetInputSourceProperty(source, kTISPropertyInputSourceType) : NULL;
      BOOL plain = kind && CFEqual(kind, kTISTypeKeyboardLayout);
      if (source) CFRelease(source);
      if (!gReviewTap || !plain) {
        liveReply(requestId, NO, gReviewTap ? @"input_method" : @"no_user_watch",
                  gReviewTap ? @"This input method needs a focused field." : @"The keyboard cannot be watched.", nil);
        return;
      }
      if (IsSecureEventInputEnabled()) {
        liveReply(requestId, NO, @"secure_input", @"macOS hides key presses now; a focused field is needed.", nil);
        return;
      }
    }
    atomic_store(&gCaptureKeys, on);
    if (on) CGEventTapEnable(gReviewTap, true);
    else if (gReviewTap && !reviewTapNeeded()) CGEventTapEnable(gReviewTap, false);
    liveReply(requestId, YES, nil, nil, nil);
  });
}

// ---------------------------------------------------------------- keys macOS hides

// While a password field anywhere has the keyboard (secure input), listeners
// hear no key at all. A hot key still arrives, so for that long the keys that
// stop or answer the agent are taken that way. `pressed` returns NO for a press
// that was not meant for it; the front app then gets it as usual. Two helpers
// can listen at once and both hear the key: while the leading one has keys
// taken, only that one hands them on. Main thread.
static BOOL (*gHiddenWanted)(CGKeyCode code);
static BOOL (*gHiddenPressed)(CGKeyCode code, int64_t tag, pid_t source);
static struct { CGKeyCode code; EventHotKeyRef ref; } gHiddenKeys[] = { { 53, NULL }, { 48, NULL } };
static const OSType kHiddenKeySignature = 'GldK';
static dispatch_source_t gHiddenTimer, gHiddenDrain;
static BOOL gHiddenLeads = NO;
static int gHiddenLock = -1; // held by the leading helper while it has keys taken

// A lock on this file ends with the process that holds it.
static int hiddenKeysLock(int how) {
  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"glide-hidden-keys.lock"];
  int file = open(path.fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
  if (file >= 0 && flock(file, how | LOCK_NB) == 0) return file;
  if (file >= 0) close(file);
  return -1;
}

static void hiddenKeyPassOn(CGKeyCode code) {
  pid_t front = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
  if (front <= 0) return;
  for (int down = 1; down >= 0; down -= 1) {
    CGEventRef event = CGEventCreateKeyboardEvent(NULL, code, down);
    if (!event) return;
    CGEventSetFlags(event, kCGEventFlagMaskNonCoalesced);
    CGEventSetIntegerValueField(event, kCGEventSourceUserData, kLiveSyntheticTag);
    CGEventPostToPid(front, event);
    CFRelease(event);
  }
}

static OSStatus hiddenKeyEvent(EventHandlerCallRef next, EventRef event, void *info) {
  (void)next; (void)info;
  EventHotKeyID key = { 0, 0 };
  GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(key), NULL, &key);
  if (key.signature != kHiddenKeySignature) return eventNotHandledErr;
  CGEventRef press = CopyEventCGEvent(event);
  int64_t tag = press ? CGEventGetIntegerValueField(press, kCGEventSourceUserData) : 0;
  pid_t source = press ? (pid_t)CGEventGetIntegerValueField(press, kCGEventSourceUnixProcessID) : 0;
  if (press) CFRelease(press);
  if (gHiddenPressed((CGKeyCode)key.id, tag, source)) return noErr;
  if (!gHiddenLeads) {
    int file = hiddenKeysLock(LOCK_SH);
    if (file < 0) return noErr; // the leading helper hands it on
    close(file);
  }
  hiddenKeyPassOn((CGKeyCode)key.id);
  return noErr;
}

static dispatch_source_t hiddenTimer(uint64_t ms, dispatch_block_t work) {
  dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
  dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, ms * NSEC_PER_MSEC), ms * NSEC_PER_MSEC, ms * NSEC_PER_MSEC / 4);
  dispatch_source_set_event_handler(timer, work);
  dispatch_resume(timer);
  return timer;
}

static void hiddenKeysSync(void) {
  if (!gHiddenWanted) return;
  BOOL any = NO;
  for (size_t index = 0; index < sizeof(gHiddenKeys) / sizeof(gHiddenKeys[0]); index += 1) {
    CGKeyCode code = gHiddenKeys[index].code;
    BOOL want = gHiddenWanted(code) && IsSecureEventInputEnabled();
    if (want && !gHiddenKeys[index].ref) {
      EventHotKeyID key = { kHiddenKeySignature, code };
      if (RegisterEventHotKey(code, 0, key, GetEventDispatcherTarget(), 0, &gHiddenKeys[index].ref) != noErr) gHiddenKeys[index].ref = NULL;
    } else if (!want && gHiddenKeys[index].ref) {
      UnregisterEventHotKey(gHiddenKeys[index].ref);
      gHiddenKeys[index].ref = NULL;
    }
    any = any || gHiddenKeys[index].ref;
  }
  if (gHiddenLeads && any && gHiddenLock < 0) gHiddenLock = hiddenKeysLock(LOCK_EX);
  else if (!any && gHiddenLock >= 0) { close(gHiddenLock); gHiddenLock = -1; }
  if (any && !gHiddenDrain) {
    // A plain run loop does not deliver hot keys by itself.
    gHiddenDrain = hiddenTimer(12, ^{
      EventTypeSpec kind = { kEventClassKeyboard, kEventHotKeyPressed };
      EventRef event = NULL;
      while (ReceiveNextEvent(1, &kind, kEventDurationNoWait, true, &event) == noErr) {
        SendEventToEventTarget(event, GetEventDispatcherTarget());
        ReleaseEvent(event);
      }
    });
  } else if (!any && gHiddenDrain) {
    dispatch_source_cancel(gHiddenDrain);
    gHiddenDrain = nil;
  }
}

static void hiddenKeysWatch(BOOL (*wanted)(CGKeyCode code), BOOL (*pressed)(CGKeyCode code, int64_t tag, pid_t source), BOOL leads) {
  gHiddenLeads = leads;
  gHiddenWanted = wanted;
  gHiddenPressed = pressed;
  EventTypeSpec kind = { kEventClassKeyboard, kEventHotKeyPressed };
  InstallEventHandler(GetEventDispatcherTarget(), hiddenKeyEvent, 1, &kind, NULL, NULL);
  if (!gHiddenTimer) gHiddenTimer = hiddenTimer(150, ^{ hiddenKeysSync(); });
}

// ---------------------------------------------------------------- the front app

// ── Private apps ──
// Apps the user has named: never in a picture, never read, never touched.
static atomic_int gHoldFrames;
static BOOL isPrivateBundle(NSString *bundle) { return bundle.length > 0 && [gPrivateBundles containsObject:bundle]; }
static BOOL isPrivatePid(pid_t pid) { return gPrivateBundles.count > 0 && pid > 0 && isPrivateBundle([NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier); }
static void privateReply(id requestId, pid_t pid) {
  NSString *name = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].localizedName ?: @"That app";
  liveReply(requestId, NO, @"private_app", [NSString stringWithFormat:@"%@ is private: the user does not want Glide to see or use it.", name], @{ @"app": name });
}
static void shutOutPrivate(NSRunningApplication *app);

// The app whose window lies on top at a place.
static pid_t pidUnder(CGPoint at) {
  NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
  for (NSDictionary *window in windows) {
    CGRect frame;
    pid_t pid = [window[(id)kCGWindowOwnerPID] intValue];
    if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)window[(id)kCGWindowBounds], &frame) || !CGRectContainsPoint(frame, at)) continue;
    if ([window[(id)kCGWindowAlpha] doubleValue] < 0.05 || [gOwnPids containsObject:@(pid)] || pid == getpid()) continue;
    return pid;
  }
  return 0;
}

static void noteFrontApp(NSRunningApplication *app) {
  if (!app) return;
  pid_t pid = app.processIdentifier;
  BOOL own = [gOwnPids containsObject:@(pid)];
  atomic_store(&gOwnFront, own ? 1 : 0);
  if (!own) atomic_store(&gLastFrontPid, pid);
}

static void startFrontWatch(void) {
  noteFrontApp(NSWorkspace.sharedWorkspace.frontmostApplication);
  if (gPrivateBundles.count) for (NSNotificationName name in @[ NSWorkspaceDidLaunchApplicationNotification, NSWorkspaceDidActivateApplicationNotification, NSWorkspaceDidUnhideApplicationNotification ])
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
      NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
      if (isPrivateBundle(app.bundleIdentifier)) shutOutPrivate(app);
    }];
  [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
    noteFrontApp(note.userInfo[NSWorkspaceApplicationKey]);
  }];
}

// Any thread but the main one. YES once that app is in front.
static BOOL activateLastFront(double waitSeconds) {
  pid_t pid = atomic_load(&gLastFrontPid);
  if (pid <= 0) return NO;
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  AXUIElementSetMessagingTimeout(app, 0.4f);
  AXError error = AXUIElementSetAttributeValue(app, kAXFrontmostAttribute, kCFBooleanTrue);
  CFRelease(app);
  if (error != kAXErrorSuccess) [[NSRunningApplication runningApplicationWithProcessIdentifier:pid] activateWithOptions:0];
  double until = liveNow() + waitSeconds;
  while (atomic_load(&gOwnFront) && liveNow() < until) usleep(5000);
  return atomic_load(&gOwnFront) == 0;
}

// Twice within a second stops the agent; once is the user at the keyboard.
static void userEscape(double now) {
  if (now - gLastEscape < 1.0) {
    gLastEscape = 0;
    inkCursorHideForUser();
    atomic_fetch_add(&gGeneration, 1);
    dispatch_async(gInputQueue, ^{ liveReleaseAll(); });
    liveEmit(@{ @"ev": @"escape2", @"t": @(now) });
    return;
  }
  gLastEscape = now;
  userActivity(@"key");
}

static BOOL liveHiddenKeyWanted(CGKeyCode code) {
  return atomic_load(&gReviewState) != 0 || (code == 53 && atomic_load(&gArmed));
}

static BOOL liveHiddenKeyPressed(CGKeyCode code, int64_t tag, pid_t source) {
  (void)source;
  if (tag == kLiveSyntheticTag) return NO; // the agent's own key, for the app
  double now = liveNow();
  int expected = 1;
  if (atomic_compare_exchange_strong(&gReviewState, &expected, code == 48 ? 2 : 3)) {
    if (code == 53) gLastEscape = now;
    return YES;
  }
  if (code == 53) userEscape(now);
  return NO;
}

static CGEventRef userTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *info) {
  (void)proxy; (void)info;
  if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
    if (gTap) CGEventTapEnable(gTap, true);
    return event;
  }
  if (CGEventGetIntegerValueField(event, kCGEventSourceUserData) == kLiveSyntheticTag) return event;
  double now = liveNow();
  switch (type) {
    case kCGEventKeyDown: {
      CGKeyCode code = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
      if (reviewClaimsKey(event, code, now)) return event;
      if (code == 53) userEscape(now);
      else userActivity(@"key");
      break;
    }
    case kCGEventFlagsChanged:
      // Shift for a capital letter of a message to the agent.
      if (atomic_load(&gCaptureKeys)) break;
      userActivity(@"key");
      break;
    case kCGEventLeftMouseDown: case kCGEventRightMouseDown: case kCGEventOtherMouseDown:
      userActivity(@"click");
      break;
    case kCGEventScrollWheel:
      userActivity(@"scroll");
      break;
    case kCGEventMouseMoved: case kCGEventLeftMouseDragged: case kCGEventRightMouseDragged: case kCGEventOtherMouseDragged: {
      double dx = (double)CGEventGetIntegerValueField(event, kCGMouseEventDeltaX);
      double dy = (double)CGEventGetIntegerValueField(event, kCGMouseEventDeltaY);
      static double wayX = 0, wayY = 0;
      if (now - gUserMoveStart > 0.3) { gUserMoveStart = now; gUserMoveAccum = 0; wayX = wayY = 0; }
      wayX += dx; wayY += dy;
      gUserMoveAccum = fabs(wayX) + fabs(wayY);
      // From where it began: a resting hand trembles back and forth, a deliberate move gets somewhere.
      if (gUserMoveAccum >= 6) { gUserMoveAccum = 0; wayX = wayY = 0; userActivity(@"mouse"); }
      break;
    }
    default:
      break;
  }
  return event;
}

static void startUserWatch(void) {
  CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventFlagsChanged)
    | CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventRightMouseDown) | CGEventMaskBit(kCGEventOtherMouseDown)
    | CGEventMaskBit(kCGEventScrollWheel) | CGEventMaskBit(kCGEventMouseMoved)
    | CGEventMaskBit(kCGEventLeftMouseDragged) | CGEventMaskBit(kCGEventRightMouseDragged) | CGEventMaskBit(kCGEventOtherMouseDragged);
  gTap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, mask, userTapCallback, NULL);
  if (!gTap) {
    liveEmit(@{ @"ev": @"error", @"code": @"no_user_watch", @"error": @"Could not watch the keyboard and mouse (Accessibility or Input Monitoring is missing). User takeover and Escape-twice will not stop Glide." });
    return;
  }
  CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, gTap, 0);
  CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
  CFRelease(source);
  CGEventTapEnable(gTap, true);
  // Created after the listener, so it sits ahead of it; idle until a review.
  gReviewTap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
    CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp) | CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventLeftMouseUp),
    reviewTapCallback, NULL);
  if (gReviewTap) {
    CFRunLoopSourceRef reviewSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, gReviewTap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), reviewSource, kCFRunLoopCommonModes);
    CFRelease(reviewSource);
    CGEventTapEnable(gReviewTap, false);
  }
}

// ---------------------------------------------------------------- system shortcuts

// Names for macOS's own keyboard shortcuts, with their ids in the user's
// shortcut settings and the factory keys. The ids from 118 on are as listed in
// github.com/yk4to/symbolic-hotkeys.nix (MIT), checked against Apple's own page of
// shortcuts (support.apple.com/102650) and the table of a Mac with macOS 27.
typedef struct { const char *name; int identifier; CGKeyCode code; CGEventFlags flags; } GlideSystemKey;
#define REN_CMD kCGEventFlagMaskCommand
#define REN_CTRL kCGEventFlagMaskControl
#define REN_ALT kCGEventFlagMaskAlternate
#define REN_SHIFT kCGEventFlagMaskShift
#define REN_FN kCGEventFlagMaskSecondaryFn
static const CGKeyCode kNoKey = 65535; // there, but without a key until the user gives it one
static const GlideSystemKey kSystemKeys[] = {
  { "menu_bar", 7, 120, REN_CTRL | REN_FN }, { "dock", 8, 99, REN_CTRL | REN_FN }, { "toolbar", 10, 96, REN_CTRL | REN_FN },
  { "floating_window", 11, 97, REN_CTRL | REN_FN }, { "active_window", 9, 118, REN_CTRL | REN_FN }, { "status_menus", 57, 100, REN_CTRL | REN_FN },
  { "keyboard_navigation", 13, 98, REN_CTRL | REN_FN }, { "next_window", 27, 50, REN_CMD },
  { "zoom", 15, 28, REN_CMD | REN_ALT }, { "zoom_in", 17, 24, REN_CMD | REN_ALT }, { "zoom_out", 19, 27, REN_CMD | REN_ALT },
  { "invert_colors", 21, 28, REN_CMD | REN_ALT | REN_CTRL }, { "more_contrast", 25, 47, REN_CMD | REN_ALT | REN_CTRL }, { "less_contrast", 26, 43, REN_CMD | REN_ALT | REN_CTRL },
  { "screenshot", 28, 20, REN_CMD | REN_SHIFT }, { "screenshot_clipboard", 29, 20, REN_CMD | REN_SHIFT | REN_CTRL },
  { "screenshot_area", 30, 21, REN_CMD | REN_SHIFT }, { "screenshot_area_clipboard", 31, 21, REN_CMD | REN_SHIFT | REN_CTRL }, { "screenshot_options", 184, 23, REN_CMD | REN_SHIFT },
  { "mission_control", 32, 126, REN_CTRL | REN_FN }, { "app_windows", 33, 125, REN_CTRL | REN_FN }, { "show_desktop", 36, 103, REN_FN },
  { "space_left", 79, 123, REN_CTRL | REN_FN }, { "space_right", 81, 124, REN_CTRL | REN_FN }, { "dock_hiding", 52, 2, REN_CMD | REN_ALT },
  { "character_viewer", 50, 49, REN_CMD | REN_CTRL }, { "voiceover", 59, 96, REN_CMD | REN_FN },
  { "previous_input_source", 60, 49, REN_CTRL }, { "next_input_source", 61, 49, REN_CTRL | REN_ALT },
  { "spotlight", 64, 49, REN_CMD }, { "finder_search", 65, 49, REN_CMD | REN_ALT }, { "look_up", 70, 2, REN_CMD | REN_CTRL }, { "help", 98, 44, REN_CMD | REN_SHIFT },
  { "previous_window", 220, 50, REN_CMD | REN_SHIFT }, { "brightness_down", 53, 107, REN_FN }, { "brightness_up", 54, 113, REN_FN },
  { "space_1", 118, kNoKey, 0 }, { "space_2", 119, kNoKey, 0 }, { "space_3", 120, kNoKey, 0 }, { "space_4", 121, kNoKey, 0 }, { "space_5", 122, kNoKey, 0 },
  { "space_6", 123, kNoKey, 0 }, { "space_7", 124, kNoKey, 0 }, { "space_8", 125, kNoKey, 0 }, { "space_9", 126, kNoKey, 0 }, { "space_10", 127, kNoKey, 0 },
  { "launchpad", 160, kNoKey, 0 }, { "do_not_disturb", 175, kNoKey, 0 }, { "stage_manager", 222, kNoKey, 0 },
  { "quick_note", 190, 12, REN_FN }, { "control_center", 211, 8, REN_FN }, { "notification_center", 212, 45, REN_FN }, { "apps", 214, 0, REN_FN | REN_SHIFT },
};

// macOS keeps these keys in a table of its own: with what the user changed or switched off,
// and with whatever this version of macOS brought. Reading it is not a public function, so
// where it is missing the user's settings file and the factory keys above are taken.
// NO: this macOS does not know the shortcut.
static BOOL systemKeyNow(GlideSystemKey entry, CGKeyCode *code, CGEventFlags *flags, BOOL *on) {
  static CGError (*value)(int, UniChar *, CGKeyCode *, uint32_t *) = NULL;
  static bool (*enabled)(int) = NULL;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    value = (CGError (*)(int, UniChar *, CGKeyCode *, uint32_t *))dlsym(RTLD_DEFAULT, "CGSGetSymbolicHotKeyValue");
    enabled = (bool (*)(int))dlsym(RTLD_DEFAULT, "CGSIsSymbolicHotKeyEnabled");
  });
  const CGEventFlags all = REN_CMD | REN_CTRL | REN_ALT | REN_SHIFT | REN_FN;
  UniChar letter = 0;
  CGKeyCode key = 0;
  uint32_t mods = 0;
  if (value && enabled) {
    if (value(entry.identifier, &letter, &key, &mods) != kCGErrorSuccess) return NO;
    *code = key;
    *flags = (CGEventFlags)mods & all;
    *on = enabled(entry.identifier);
    return YES;
  }
  *code = entry.code;
  *flags = entry.flags;
  *on = entry.code != kNoKey;
  NSDictionary *file = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("AppleSymbolicHotKeys"), CFSTR("com.apple.symbolichotkeys")));
  NSDictionary *own = [file isKindOfClass:[NSDictionary class]] ? file[[@(entry.identifier) stringValue]] : nil;
  if (![own isKindOfClass:[NSDictionary class]]) return YES;
  if (own[@"enabled"]) *on = [own[@"enabled"] boolValue];
  NSArray *parameters = [own[@"value"] isKindOfClass:[NSDictionary class]] ? own[@"value"][@"parameters"] : nil;
  if ([parameters isKindOfClass:[NSArray class]] && parameters.count >= 3 && [parameters[1] integerValue] != kNoKey) {
    *code = (CGKeyCode)[parameters[1] unsignedShortValue];
    *flags = (CGEventFlags)[parameters[2] unsignedLongLongValue] & all;
  }
  return YES;
}

static const GlideSystemKey *systemKeyNamed(NSString *name) {
  for (size_t index = 0; index < sizeof(kSystemKeys) / sizeof(kSystemKeys[0]); index += 1) if ([name isEqualToString:@(kSystemKeys[index].name)]) return &kSystemKeys[index];
  return NULL;
}

static void tapSystemKey(CGKeyCode code, CGEventFlags flags) {
  CGEventFlags now = 0;
  for (size_t mod = 0; mod < sizeof(kLiveModifiers) / sizeof(kLiveModifiers[0]); mod += 1) {
    if (flags & kLiveModifiers[mod].flag) { now |= kLiveModifiers[mod].flag; postKeyEvent(kLiveModifiers[mod].code, YES, now); }
  }
  postKeyEvent(code, YES, flags);
  usleep(12000);
  postKeyEvent(code, NO, flags);
  for (size_t mod = sizeof(kLiveModifiers) / sizeof(kLiveModifiers[0]); mod-- > 0;) {
    if (flags & kLiveModifiers[mod].flag) { now &= ~kLiveModifiers[mod].flag; postKeyEvent(kLiveModifiers[mod].code, NO, now); }
  }
}

static void liveSymbolic(NSDictionary *request) {
  id requestId = request[@"id"];
  NSString *name = [request[@"name"] isKindOfClass:[NSString class]] ? [request[@"name"] lowercaseString] : @"";
  const GlideSystemKey *entry = systemKeyNamed(name);
  if (!entry) {
    NSMutableArray *known = [NSMutableArray array];
    for (size_t index = 0; index < sizeof(kSystemKeys) / sizeof(kSystemKeys[0]); index += 1) [known addObject:@(kSystemKeys[index].name)];
    liveReply(requestId, NO, @"unknown_shortcut", [NSString stringWithFormat:@"Unknown system shortcut \"%@\". Known: %@.", name, [known componentsJoinedByString:@", "]], nil);
    return;
  }
  CGKeyCode code = 0;
  CGEventFlags flags = 0;
  BOOL on = NO, known = systemKeyNow(*entry, &code, &flags, &on);
  NSDictionary *keys = known ? @{ @"code": @(code), @"flags": @(flags), @"on": @(on) } : nil;
  if (!known) { liveReply(requestId, NO, @"shortcut_missing", [NSString stringWithFormat:@"This macOS has no %@ shortcut. Use another way.", name], nil); return; }
  if (!on) { liveReply(requestId, NO, @"shortcut_off", [NSString stringWithFormat:@"The %@ shortcut is switched off in System Settings. Use another way.", name], keys); return; }
  if (code == kNoKey) { liveReply(requestId, NO, @"no_key", [NSString stringWithFormat:@"The %@ shortcut has no key on this Mac. Use another way.", name], keys); return; }
  if ([request[@"tell"] boolValue]) { liveReply(requestId, YES, nil, nil, keys); return; }
  // These do something in the app in front.
  if ([@[ @"next_window", @"previous_window", @"toolbar", @"floating_window", @"look_up", @"help" ] containsObject:name] && isPrivatePid(axFrontPid())) { privateReply(requestId, axFrontPid()); return; }
  if (gHeldFlags || gHeldKeys.count || gHeldButtons) { liveReply(requestId, NO, @"held", @"Write release before a system shortcut.", nil); return; }
  tapSystemKey(code, flags);
  liveReply(requestId, YES, nil, nil, nil);
}

// {"to":n}: the desktop with that number on the screen that has the menu bar. Its own key when
// the user has one switched on, else step by step, each one waited for.
static void goToSpace(NSDictionary *request, unsigned long long generation) {
  id requestId = request[@"id"];
  static int (*connection)(void) = NULL;
  static CFArrayRef (*displays)(int) = NULL;
  static CFStringRef (*active)(int) = NULL;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    connection = (int (*)(void))dlsym(RTLD_DEFAULT, "CGSMainConnectionID");
    displays = (CFArrayRef (*)(int))dlsym(RTLD_DEFAULT, "CGSCopyManagedDisplaySpaces");
    active = (CFStringRef (*)(int))dlsym(RTLD_DEFAULT, "CGSCopyActiveMenuBarDisplayIdentifier");
  });
  NSInteger wanted = [request[@"to"] isKindOfClass:[NSNumber class]] ? [request[@"to"] integerValue] : 0;
  __block NSInteger there = -1, target = -1, desktops = 0;
  BOOL (^look)(void) = ^BOOL {
    if (!connection || !displays) return NO;
    NSArray *all = CFBridgingRelease(displays(connection()));
    NSString *screen = active ? CFBridgingRelease(active(connection())) : nil;
    NSDictionary *mine = nil;
    for (NSDictionary *one in [all isKindOfClass:[NSArray class]] ? all : @[]) if (!mine || [one[@"Display Identifier"] isEqual:screen]) mine = one;
    there = target = -1; desktops = 0;
    NSArray *spaces = mine[@"Spaces"];
    for (NSUInteger index = 0; index < spaces.count; index += 1) {
      if ([spaces[index][@"ManagedSpaceID"] isEqual:mine[@"Current Space"][@"ManagedSpaceID"]]) there = (NSInteger)index;
      // A window in full screen has a space of its own, which is no desktop.
      if ([spaces[index][@"type"] integerValue] == 0) { desktops += 1; if (desktops == wanted) target = (NSInteger)index; }
    }
    return there >= 0;
  };
  if (!look()) { liveReply(requestId, NO, @"no_spaces", @"The desktops of this Mac cannot be read.", nil); return; }
  NSDictionary *seen = @{ @"at": @(there), @"target": @(target), @"desktops": @(desktops) };
  if (target < 0) { liveReply(requestId, NO, @"no_space", [NSString stringWithFormat:@"There is no desktop %ld; there are %ld.", (long)wanted, (long)desktops], seen); return; }
  if ([request[@"tell"] boolValue] || there == target) { liveReply(requestId, YES, nil, nil, seen); return; }
  CGKeyCode code = 0;
  CGEventFlags flags = 0;
  BOOL on = NO;
  const GlideSystemKey *own = systemKeyNamed([NSString stringWithFormat:@"space_%ld", (long)wanted]);
  if (own && systemKeyNow(*own, &code, &flags, &on) && on && code != kNoKey) { tapSystemKey(code, flags); liveReply(requestId, YES, nil, nil, seen); return; }
  while (there != target && atomic_load(&gGeneration) == generation) {
    const GlideSystemKey *step = systemKeyNamed(target > there ? @"space_right" : @"space_left");
    if (!step || !systemKeyNow(*step, &code, &flags, &on) || !on || code == kNoKey) { liveReply(requestId, NO, @"shortcut_off", @"The shortcuts between desktops are switched off in System Settings.", seen); return; }
    NSInteger before = there;
    tapSystemKey(code, flags);
    for (double end = liveNow() + 1.2; there == before && liveNow() < end;) { usleep(20000); if (!look()) break; }
    if (there == before) { liveReply(requestId, NO, @"space_stuck", @"The desktop did not change.", seen); return; }
  }
  liveReply(requestId, there == target, there == target ? nil : @"cancelled", there == target ? nil : @"Interrupted.", seen);
}

// ---------------------------------------------------------------- paste

// Hands the text over only when an app asks for it, so a paste is known to
// have been read instead of hoped to have been.
@interface GlidePasteSource : NSObject <NSPasteboardItemDataProvider>
@property(nonatomic, copy) NSString *text;
@property(nonatomic, copy) NSString *html;
@property(atomic) double readAt;
@end
@implementation GlidePasteSource
- (void)pasteboard:(NSPasteboard *)pasteboard item:(NSPasteboardItem *)item provideDataForType:(NSPasteboardType)type {
  (void)pasteboard;
  self.readAt = liveNow();
  if ([type isEqualToString:NSPasteboardTypeHTML]) [item setString:self.html ?: @"" forType:type];
  else [item setString:self.text ?: @"" forType:type];
}
@end

static void livePaste(NSDictionary *request, unsigned long long generation) {
  id requestId = request[@"id"];
  NSString *text = [request[@"text"] isKindOfClass:[NSString class]] ? request[@"text"] : @"";
  NSString *html = [request[@"html"] isKindOfClass:[NSString class]] ? request[@"html"] : nil;
  if (!text.length && !html.length) { liveReply(requestId, NO, @"usage", @"paste needs text.", nil); return; }
  if (gHeldFlags) { liveReply(requestId, NO, @"held", @"Release held modifiers before paste.", nil); return; }
  GlidePasteSource *source = [[GlidePasteSource alloc] init];
  source.text = text;
  source.html = html;
  NSMutableArray<NSPasteboardItem *> *saved = [NSMutableArray array];
  __block NSInteger mine = 0;
  dispatch_sync(dispatch_get_main_queue(), ^{
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    NSUInteger bytes = 0;
    for (NSPasteboardItem *item in board.pasteboardItems) {
      NSPasteboardItem *copy = [[NSPasteboardItem alloc] init];
      for (NSPasteboardType type in item.types) {
        NSData *data = [item dataForType:type];
        if (!data || bytes + data.length > 64 * 1024 * 1024) continue;
        bytes += data.length;
        [copy setData:data forType:type];
      }
      if (copy.types.count) [saved addObject:copy];
    }
    NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
    NSMutableArray *types = [NSMutableArray arrayWithObject:NSPasteboardTypeString];
    if (html.length) [types insertObject:NSPasteboardTypeHTML atIndex:0];
    [item setDataProvider:source forTypes:types];
    // Clipboard managers leave these alone.
    [item setString:@"" forType:@"org.nspasteboard.TransientType"];
    [item setString:@"" forType:@"org.nspasteboard.AutoGeneratedType"];
    [board clearContents];
    [board writeObjects:@[ item ]];
    mine = board.changeCount;
  });
  usleep(15000);
  source.readAt = 0;
  NSString *error = nil;
  liveTapKey(@"v", @"cmd", &error);
  double until = liveNow() + fmax(0.5, fmin(8, numberField(request, @"waitMs", 2500) / 1000.0));
  while (source.readAt <= 0 && liveNow() < until && atomic_load(&gGeneration) == generation) usleep(4000);
  BOOL read = source.readAt > 0;
  // An app may ask for a second flavour right after the first.
  while (read && liveNow() - source.readAt < 0.15) usleep(10000);
  __block BOOL conflict = NO;
  dispatch_sync(dispatch_get_main_queue(), ^{
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    conflict = board.changeCount != mine;
    if (conflict) return; // the user copied something meanwhile: that stays
    [board clearContents];
    if (saved.count) [board writeObjects:saved];
  });
  if (read) liveReply(requestId, YES, nil, nil, @{ @"characters": @(text.length) });
  else if (atomic_load(&gGeneration) != generation) liveReply(requestId, NO, @"cancelled", @"Interrupted before the app read the paste.", nil);
  else liveReply(requestId, NO, @"paste_unread", conflict ? @"Something else changed the clipboard, so the paste may have gone wrong. Check the field." : @"No app read the paste: no text field has the keyboard, or this app does not paste with cmd+v. Click the field first, or use text.", nil);
}

// ---------------------------------------------------------------- words on screen
//
// Apple's text recognition, on this Mac. Its careful model is prepared by macOS
// once for every new build of a program, which takes about half a minute, so
// `livedesk warm` does that ahead of time and leaves a note. Until then the
// quick model answers.

static dispatch_queue_t gReadQueue;

static NSString *carefulNote(void) {
  NSString *program = NSBundle.mainBundle.executablePath ?: @"";
  NSDate *built = [NSFileManager.defaultManager attributesOfItemAtPath:program error:nil].fileModificationDate;
  NSString *folder = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"dev.glide.app"];
  return [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"reads-%.0f-%@", built.timeIntervalSince1970, [NSProcessInfo.processInfo.operatingSystemVersionString stringByReplacingOccurrencesOfString:@"/" withString:@"-"]]];
}

static NSArray<VNRecognizedTextObservation *> *recognise(CGImageRef image, BOOL careful) {
  VNRecognizeTextRequest *request = [[VNRecognizeTextRequest alloc] init];
  request.recognitionLevel = careful ? VNRequestTextRecognitionLevelAccurate : VNRequestTextRecognitionLevelFast;
  request.usesLanguageCorrection = NO; // names and commands stay as they are written
  if (careful) { if (@available(macOS 13.0, *)) request.automaticallyDetectsLanguage = YES; }
  VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:image options:@{}];
  return [handler performRequests:@[ request ] error:nil] ? request.results : nil;
}

static CGRect readFrame(CGRect box, CGRect area) { // Vision counts from the lower left, 0 to 1
  return CGRectMake(area.origin.x + box.origin.x * area.size.width, area.origin.y + (1 - box.origin.y - box.size.height) * area.size.height,
                    box.size.width * area.size.width, box.size.height * area.size.height);
}

// Where words stand as words: "8" is not in "89", nor "No" in "Notes".
static NSRange wholeWords(NSString *text, NSString *wanted) {
  if (!wanted.length) return NSMakeRange(NSNotFound, 0);
  NSMutableCharacterSet *joins = [NSMutableCharacterSet decimalDigitCharacterSet];
  [joins addCharactersInRange:NSMakeRange('a', 26)];
  [joins addCharactersInRange:NSMakeRange('A', 26)];
  [joins addCharactersInRange:NSMakeRange(0xC0, 0x18F)];
  for (NSUInteger from = 0; from < text.length; ) {
    NSRange range = [text rangeOfString:wanted options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch range:NSMakeRange(from, text.length - from)];
    if (range.location == NSNotFound) return range;
    NSUInteger end = NSMaxRange(range);
    BOOL left = range.location > 0 && [joins characterIsMember:[text characterAtIndex:range.location - 1]] && [joins characterIsMember:[text characterAtIndex:range.location]];
    BOOL right = end < text.length && [joins characterIsMember:[text characterAtIndex:end]] && [joins characterIsMember:[text characterAtIndex:end - 1]];
    if (!left && !right) return range;
    from = range.location + 1;
  }
  return NSMakeRange(NSNotFound, 0);
}

static NSArray<NSDictionary *> *readWords(CGImageRef image, CGRect area, NSString *wanted) {
  BOOL careful = [NSFileManager.defaultManager fileExistsAtPath:carefulNote()];
  NSMutableArray<NSDictionary *> *lines = [NSMutableArray array];
  for (VNRecognizedTextObservation *observation in recognise(image, careful)) {
    VNRecognizedText *text = [observation topCandidates:1].firstObject;
    if (!text.string.length) continue;
    NSMutableDictionary *line = [@{ @"text": text.string, @"frame": rectJSON(readFrame(observation.boundingBox, area)) } mutableCopy];
    NSRange range = wholeWords(text.string, wanted);
    VNRectangleObservation *box = range.location != NSNotFound ? [text boundingBoxForRange:range error:nil] : nil;
    if (box) { line[@"hit"] = rectJSON(readFrame(box.boundingBox, area)); line[@"found"] = [text.string substringWithRange:range]; }
    [lines addObject:line];
  }
  return lines;
}

// Run once in the background after a build or a macOS update.
static int warmReading(void) {
  NSString *note = carefulNote();
  NSFileManager *files = NSFileManager.defaultManager;
  if ([files fileExistsAtPath:note]) return 0;
  setpriority(PRIO_PROCESS, 0, 10);
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef context = CGBitmapContextCreate(NULL, 480, 80, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedFirst);
  CGColorSpaceRelease(space);
  if (!context) return 1;
  CGContextSetRGBFillColor(context, 1, 1, 1, 1);
  CGContextFillRect(context, CGRectMake(0, 0, 480, 80));
  [NSGraphicsContext saveGraphicsState];
  NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
  [@"Glide can read this" drawAtPoint:NSMakePoint(20, 24) withAttributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:28] }];
  [NSGraphicsContext restoreGraphicsState];
  CGImageRef image = CGBitmapContextCreateImage(context);
  CGContextRelease(context);
  BOOL read = recognise(image, YES) != nil;
  CGImageRelease(image);
  if (!read) return 1;
  NSString *folder = note.stringByDeletingLastPathComponent;
  [files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
  for (NSString *old in [files contentsOfDirectoryAtPath:folder error:nil]) if ([old hasPrefix:@"reads-"]) [files removeItemAtPath:[folder stringByAppendingPathComponent:old] error:nil];
  return [NSData.data writeToFile:note atomically:YES] ? 0 : 1;
}

// ---------------------------------------------------------------- capture

// Mean luma of each thumbnail cell, sampled every 3rd pixel (BGRA).
static void liveLumaGrid(const uint8_t *base, size_t width, size_t height, size_t stride, uint8_t *out) {
  for (int cy = 0; cy < kThumbH; cy += 1) {
    size_t y0 = cy * height / kThumbH, y1 = (cy + 1) * height / kThumbH;
    for (int cx = 0; cx < kThumbW; cx += 1) {
      size_t x0 = cx * width / kThumbW, x1 = (cx + 1) * width / kThumbW;
      uint64_t sum = 0, samples = 0;
      for (size_t y = y0; y < y1; y += 3) {
        const uint8_t *row = base + y * stride;
        for (size_t x = x0; x < x1; x += 3) {
          const uint8_t *pixel = row + x * 4;
          sum += (pixel[2] * 3u + pixel[1] * 6u + pixel[0]) / 10u;
          samples += 1;
        }
      }
      out[cy * kThumbW + cx] = samples ? (uint8_t)(sum / samples) : 0;
    }
  }
}

static int liveGridChanged(const uint8_t *previous, const uint8_t *next) {
  int changed = 0;
  for (int index = 0; index < kThumbW * kThumbH; index += 1) {
    if (abs((int)next[index] - (int)previous[index]) > 2) changed += 1;
  }
  return changed;
}

// The grid above averages 21x24 pixels into one number, so a typed letter or a
// counter going from 5 to 6 does not show in it. This compares every pixel.
typedef struct { long pixels; int minX, minY, maxX, maxY; } GlideLiveDiff;

@interface GlideLivePlane : NSObject
// Differences from the picture of the last call, which this one replaces.
// Pixels inside `without` (two rectangles) are not counted.
- (GlideLiveDiff)diff:(const uint8_t *)base width:(size_t)width height:(size_t)height stride:(size_t)stride without:(const CGRect *)without;
@end
@implementation GlideLivePlane { NSMutableData *_luma; size_t _width, _height; }
- (GlideLiveDiff)diff:(const uint8_t *)base width:(size_t)width height:(size_t)height stride:(size_t)stride without:(const CGRect *)without {
  GlideLiveDiff diff = { 0, INT_MAX, INT_MAX, -1, -1 };
  BOOL fresh = !_luma || _width != width || _height != height;
  if (fresh) { _luma = [NSMutableData dataWithLength:width * height]; _width = width; _height = height; }
  uint8_t *luma = _luma.mutableBytes;
  uint8_t *line = malloc(width);
  if (!line) return diff;
  for (size_t y = 0; y < height; y += 1) {
    const uint8_t *row = base + y * stride;
    uint8_t *old = luma + y * width;
    for (size_t x = 0; x < width; x += 1) line[x] = (uint8_t)((row[x * 4 + 2] * 2u + row[x * 4 + 1] * 5u + row[x * 4]) >> 3);
    if (!fresh && memcmp(line, old, width) != 0) {
      for (size_t x = 0; x < width; x += 1) {
        if (abs((int)line[x] - (int)old[x]) <= 12) continue;
        if (without && (CGRectContainsPoint(without[0], CGPointMake(x, y)) || CGRectContainsPoint(without[1], CGPointMake(x, y)))) continue;
        diff.pixels += 1;
        if ((int)x < diff.minX) diff.minX = (int)x;
        if ((int)x > diff.maxX) diff.maxX = (int)x;
        if ((int)y < diff.minY) diff.minY = (int)y;
        if ((int)y > diff.maxY) diff.maxY = (int)y;
      }
    }
    memcpy(old, line, width);
  }
  free(line);
  if (fresh) diff = (GlideLiveDiff){ (long)(width * height), 0, 0, (int)width - 1, (int)height - 1 };
  return diff;
}
@end

// A text caret going on or off says nothing about what the agent did.
static BOOL liveIsCaret(GlideLiveDiff diff) {
  return diff.pixels > 0 && diff.maxX - diff.minX < 3 && diff.maxY - diff.minY < 40;
}

static void liveFreeCopy(void *info, const void *data, size_t size) {
  (void)info; (void)size;
  free((void *)data);
}

// A real copy: the capture buffer is reused by ScreenCaptureKit.
static CGImageRef liveCopyImage(const uint8_t *base, size_t width, size_t height, size_t stride) {
  size_t bytes = stride * height;
  void *copy = malloc(bytes);
  if (!copy) return NULL;
  memcpy(copy, base, bytes);
  CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, copy, bytes, liveFreeCopy);
  if (!provider) { free(copy); return NULL; }
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGImageRef image = CGImageCreate(width, height, 8, 32, stride, space,
    (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little, provider, NULL, false, kCGRenderingIntentDefault);
  CGColorSpaceRelease(space);
  CGDataProviderRelease(provider);
  return image;
}

// Aspect fit of `source` in `box`; within two pixels of the box it fills
// the box (the picture was sized for that display).
static CGRect liveFit(CGSize source, CGRect box) {
  if (source.width <= 0 || source.height <= 0 || box.size.width <= 0 || box.size.height <= 0) return box;
  double scale = fmin(box.size.width / source.width, box.size.height / source.height);
  double width = fmin(box.size.width, round(source.width * scale));
  double height = fmin(box.size.height, round(source.height * scale));
  if (box.size.width - width <= 2 && box.size.height - height <= 2) return box;
  return CGRectMake(box.origin.x + floor((box.size.width - width) / 2), box.origin.y + floor((box.size.height - height) / 2), width, height);
}

// Picture pixels per point as the old single-display mode measured it.
static double liveLegacyScale(CGDirectDisplayID displayID, CGRect bounds) {
  double pixelsWide = (double)CGDisplayPixelsWide(displayID);
  return bounds.size.width > 0 ? fmax(1, pixelsWide / bounds.size.width) : 1;
}

static NSDictionary *displayJSON(CGDirectDisplayID displayID, CGRect bounds, double scale) {
  return @{ @"id": @(displayID), @"x": @(bounds.origin.x), @"y": @(bounds.origin.y), @"w": @(bounds.size.width), @"h": @(bounds.size.height), @"scale": @(scale) };
}

@class GlideLiveCapture;
static double inkBackingScale(CGDirectDisplayID displayID, CGRect bounds);

@interface GlideDisplaySlot : NSObject <SCStreamOutput, SCStreamDelegate>
@property(nonatomic, weak) GlideLiveCapture *owner;
@property(nonatomic) CGDirectDisplayID displayID;
@property(nonatomic) CGRect bounds;        // desktop points
@property(nonatomic) double scale;         // legacy measure, reported in JSON
@property(nonatomic, strong) SCDisplay *display;
@property(nonatomic, strong) SCStream *stream;
@property(nonatomic, strong) SCStreamConfiguration *config;
@property(nonatomic, strong) GlideDisplaySlot *mirrorOf; // QA-only fake display
@property(nonatomic) BOOL running;         // frames queue
@property(nonatomic) BOOL dirty;           // frames queue: new picture since the last composite
- (CGImageRef)image;
- (BOOL)stale;
@end

@interface GlideRegion : NSObject
@property(nonatomic, strong) GlideDisplaySlot *slot;
@property(nonatomic) BOOL main;
@property(nonatomic) CGRect rect;          // picture pixels
@end
@implementation GlideRegion
@end

@interface GlideLiveCapture : NSObject
@property(nonatomic, copy) NSString *directory;
@property(nonatomic) double quality;
@property(nonatomic) double heartbeat;
@property(nonatomic) double fps;
@property(nonatomic) double maxEdge;
@property(nonatomic) BOOL allDisplays;
@property(nonatomic) CGDirectDisplayID requestedDisplay;
@property(nonatomic, copy) NSArray *excludePids;
- (void)shutOut:(NSRunningApplication *)app; // a private app has come up
@property(nonatomic) int debugExtra;
@property(nonatomic, readonly) dispatch_queue_t framesQueue;
- (void)startWithContent:(SCShareableContent *)content;
- (void)slotDidSample:(GlideDisplaySlot *)slot at:(double)now;
- (void)slotStopped:(GlideDisplaySlot *)slot error:(NSError *)error;
- (void)focus:(CGDirectDisplayID)displayID reply:(id)requestId;
- (void)refreshDisplays;
- (void)stopAllWithin:(double)seconds;
- (void)zoom:(CGRect)area maxEdge:(double)maxEdge reply:(id)requestId;
- (void)words:(CGRect)area find:(NSString *)wanted reply:(id)requestId;
- (void)record:(NSDictionary *)request;
- (void)stopRecording:(id)requestId;
@end

@implementation GlideDisplaySlot {
  GlideLivePlane *_plane;
  CGImageRef _image;
}

- (void)dealloc {
  if (_image) CGImageRelease(_image);
}

- (CGImageRef)image {
  return self.mirrorOf ? [self.mirrorOf image] : _image;
}

- (BOOL)stale {
  if (self.mirrorOf) return [self.mirrorOf stale];
  return !self.running || !_image;
}

- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer ofType:(SCStreamOutputType)type {
  if (type != SCStreamOutputTypeScreen || !CMSampleBufferIsValid(sampleBuffer) || atomic_load(&gHoldFrames)) return;
  CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, false);
  if (attachments && CFArrayGetCount(attachments) > 0) {
    NSDictionary *info = (__bridge NSDictionary *)CFArrayGetValueAtIndex(attachments, 0);
    NSNumber *status = info[SCStreamFrameInfoStatus];
    if (status && status.integerValue != SCFrameStatusComplete) return;
  }
  CVPixelBufferRef buffer = CMSampleBufferGetImageBuffer(sampleBuffer);
  if (!buffer) return;
  double now = liveNow();
  CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
  const uint8_t *base = CVPixelBufferGetBaseAddress(buffer);
  size_t width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer);
  size_t stride = CVPixelBufferGetBytesPerRow(buffer);
  BOOL changed = YES;
  if (base && width >= (size_t)kThumbW && height >= (size_t)kThumbH) {
    if (!_plane) _plane = [[GlideLivePlane alloc] init];
    changed = [_plane diff:base width:width height:height stride:stride without:NULL].pixels > 0;
  }
  CGImageRef image = (base && (changed || !_image)) ? liveCopyImage(base, width, height, stride) : NULL;
  CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
  self.running = YES;
  if (image) {
    if (_image) CGImageRelease(_image);
    _image = image;
    self.dirty = YES;
  }
  [self.owner slotDidSample:self at:now];
}

- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
  GlideLiveCapture *owner = self.owner;
  if (!owner) return;
  dispatch_async(owner.framesQueue, ^{ [owner slotStopped:self error:error]; });
}
@end

// One movie file. The stream writes it by itself; stopping waits until the
// file is complete.
@interface GlideMovie : NSObject <SCStreamDelegate, SCRecordingOutputDelegate>
@property(nonatomic, strong) SCStream *stream;
@property(nonatomic, strong) id output;
@property(nonatomic, copy) NSString *path;
@property(atomic, copy) NSString *failure;
- (BOOL)finishWithin:(double)seconds;
@end
@implementation GlideMovie { dispatch_semaphore_t _done; }
- (instancetype)init { if ((self = [super init])) _done = dispatch_semaphore_create(0); return self; }
- (void)recordingOutputDidFinishRecording:(SCRecordingOutput *)output API_AVAILABLE(macos(15.0)) { (void)output; dispatch_semaphore_signal(_done); }
- (void)recordingOutput:(SCRecordingOutput *)output didFailWithError:(NSError *)error API_AVAILABLE(macos(15.0)) {
  (void)output;
  self.failure = error.localizedDescription;
  liveEmit(@{ @"ev": @"error", @"code": @"record_failed", @"error": error.localizedDescription ?: @"The recording stopped." });
  dispatch_semaphore_signal(_done);
}
- (BOOL)finishWithin:(double)seconds {
  [self.stream stopCaptureWithCompletionHandler:^(NSError *error) { (void)error; }];
  BOOL finished = dispatch_semaphore_wait(_done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC))) == 0;
  return finished && !self.failure;
}
@end

// The colour that most of a picture has, exactly: {colour: "#3c9f1a", share: 75}. The model sees a JPEG and can only guess.
static NSDictionary *mostColour(CGImageRef image) {
  size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image), row = w * 4;
  uint32_t *pixels = w && h ? calloc(h, row) : NULL;
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef context = pixels ? CGBitmapContextCreate(pixels, w, h, 8, row, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big) : NULL;
  CGColorSpaceRelease(space);
  NSDictionary *found = @{};
  if (context) {
    CGContextDrawImage(context, CGRectMake(0, 0, w, h), image);
    CGContextRelease(context);
    NSCountedSet *seen = [NSCountedSet set];
    size_t step = MAX((size_t)1, (size_t)sqrt(w * h / 20000.0)), looked = 0;
    for (size_t y = step / 2; y < h; y += step) for (size_t x = step / 2; x < w; x += step) { [seen addObject:@(CFSwapInt32BigToHost(pixels[y * w + x]) >> 8)]; looked += 1; }
    NSNumber *most = nil;
    for (NSNumber *one in seen) if (!most || [seen countForObject:one] > [seen countForObject:most]) most = one;
    if (most) found = @{ @"colour": [NSString stringWithFormat:@"#%06x", most.unsignedIntValue], @"share": @((int)lround(100.0 * [seen countForObject:most] / looked)) };
  }
  free(pixels);
  return found;
}

@implementation GlideLiveCapture {
  GlideMovie *_movie;
  NSMutableDictionary<NSNumber *, GlideDisplaySlot *> *_slots;
  NSArray<SCRunningApplication *> *_excluded;
  BOOL _selfExcluded;
  size_t _pictureW, _pictureH;
  CGContextRef _context;
  uint8_t _thumb[kThumbW * kThumbH];
  BOOL _hasThumb;
  GlideLivePlane *_plane;
  CGPoint _lastPointer; // picture pixels
  double _lastEmit;
  BOOL _sampleSinceEmit;
  unsigned long long _seq;
  BOOL _encoding, _pending, _scheduled, _started;
  int _startedStreams;
  NSString *_lastLayoutKey;
  CGDirectDisplayID _lastMain;
  double _mainSince;
  dispatch_queue_t _encodeQueue;
  dispatch_source_t _timer;
}

- (instancetype)init {
  if ((self = [super init])) {
    _framesQueue = dispatch_queue_create("glide.live.frames", DISPATCH_QUEUE_SERIAL);
    _encodeQueue = dispatch_queue_create("glide.live.encode", DISPATCH_QUEUE_SERIAL);
    _slots = [NSMutableDictionary dictionary];
    _lastLayoutKey = @"";
  }
  return self;
}

- (void)dealloc {
  if (_context) CGContextRelease(_context);
}

// Real displays first, left to right, then the QA fakes.
- (NSArray<GlideDisplaySlot *> *)orderedSlots {
  return [_slots.allValues sortedArrayUsingComparator:^NSComparisonResult(GlideDisplaySlot *a, GlideDisplaySlot *b) {
    if ((a.mirrorOf != nil) != (b.mirrorOf != nil)) return a.mirrorOf ? NSOrderedDescending : NSOrderedAscending;
    if (a.bounds.origin.x != b.bounds.origin.x) return a.bounds.origin.x < b.bounds.origin.x ? NSOrderedAscending : NSOrderedDescending;
    if (a.bounds.origin.y != b.bounds.origin.y) return a.bounds.origin.y < b.bounds.origin.y ? NSOrderedAscending : NSOrderedDescending;
    return a.displayID < b.displayID ? NSOrderedAscending : a.displayID > b.displayID ? NSOrderedDescending : NSOrderedSame;
  }];
}

- (NSArray<SCDisplay *> *)wantedDisplays:(SCShareableContent *)content {
  if (self.allDisplays) return content.displays;
  for (SCDisplay *display in content.displays) if (display.displayID == self.requestedDisplay) return @[display];
  return @[];
}

- (NSArray<SCRunningApplication *> *)excludedApplications:(SCShareableContent *)content {
  NSMutableArray<SCRunningApplication *> *excluded = [NSMutableArray array];
  pid_t own = getpid();
  _selfExcluded = NO;
  for (SCRunningApplication *app in content.applications) {
    BOOL drop = app.processID == own;
    if (drop) _selfExcluded = YES;
    for (NSNumber *pid in self.excludePids) if ([pid isKindOfClass:[NSNumber class]] && pid.intValue == app.processID) drop = YES;
    if (isPrivateBundle(app.bundleIdentifier)) drop = YES;
    if (drop) [excluded addObject:app];
  }
  return excluded;
}

- (GlideDisplaySlot *)slotForDisplay:(SCDisplay *)display {
  GlideDisplaySlot *slot = [[GlideDisplaySlot alloc] init];
  slot.owner = self;
  slot.display = display;
  slot.displayID = display.displayID;
  slot.bounds = CGDisplayBounds(display.displayID);
  slot.scale = liveLegacyScale(display.displayID, slot.bounds);
  return slot;
}

- (void)sizePicture {
  NSArray<GlideDisplaySlot *> *slots = [self orderedSlots];
  GlideDisplaySlot *largest = nil;
  for (GlideDisplaySlot *slot in slots) {
    if (!largest || slot.bounds.size.width * slot.bounds.size.height > largest.bounds.size.width * largest.bounds.size.height) largest = slot;
  }
  CGRect bounds = largest.bounds;
  double scale = largest.scale;
  double longest = fmax(bounds.size.width, bounds.size.height);
  double width, height;
  if (slots.count <= 1) {
    // Exactly the old single-display size.
    double factor = fmin(1.0, self.maxEdge / longest) * (longest * scale > self.maxEdge ? 1.0 : scale);
    width = bounds.size.width * factor;
    height = bounds.size.height * factor;
  } else {
    double aspect = bounds.size.width / bounds.size.height / (1 - kStripFraction);
    if (aspect >= 1) { width = self.maxEdge; height = self.maxEdge / aspect; }
    else { height = self.maxEdge; width = self.maxEdge * aspect; }
    double cap = bounds.size.width * (longest * scale > self.maxEdge ? 1.0 : scale);
    double mainWidth = width * (1 - kStripFraction);
    if (mainWidth > cap) { width *= cap / mainWidth; height *= cap / mainWidth; }
  }
  _pictureW = (size_t)fmax(2, llround(width)) & ~(size_t)1;
  _pictureH = (size_t)fmax(2, llround(height)) & ~(size_t)1;
}

- (double)stripWidthFor:(NSUInteger)count {
  return count > 1 ? round((double)_pictureW * kStripFraction) : 0;
}

- (CGSize)streamSizeFor:(GlideDisplaySlot *)slot {
  double strip = [self stripWidthFor:_slots.count];
  CGRect fit = liveFit(slot.bounds.size, CGRectMake(0, 0, (double)_pictureW - strip, (double)_pictureH));
  double nativeW = slot.bounds.size.width * slot.scale, nativeH = slot.bounds.size.height * slot.scale;
  double factor = fmin(1.0, fmin(nativeW / fit.size.width, nativeH / fit.size.height));
  size_t width = (size_t)fmax(2, llround(fit.size.width * factor)) & ~(size_t)1;
  size_t height = (size_t)fmax(2, llround(fit.size.height * factor)) & ~(size_t)1;
  return CGSizeMake(width, height);
}

- (void)startSlot:(GlideDisplaySlot *)slot done:(void (^)(BOOL ok))done {
  SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:slot.display excludingApplications:_excluded ?: @[] exceptingWindows:@[]];
  CGSize size = [self streamSizeFor:slot];
  SCStreamConfiguration *config = [[SCStreamConfiguration alloc] init];
  config.width = (size_t)size.width;
  config.height = (size_t)size.height;
  config.minimumFrameInterval = CMTimeMake(1000, (int32_t)llround(self.fps * 1000));
  config.pixelFormat = kCVPixelFormatType_32BGRA;
  config.showsCursor = YES;
  config.queueDepth = 4;
  config.colorSpaceName = kCGColorSpaceSRGB;
  slot.config = config;
  SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:slot];
  NSError *addError = nil;
  if (![stream addStreamOutput:slot type:SCStreamOutputTypeScreen sampleHandlerQueue:_framesQueue error:&addError]) {
    liveEmit(@{ @"ev": @"error", @"code": @"display_stream_failed", @"displayId": @(slot.displayID),
                @"error": addError.localizedDescription ?: @"Could not add a stream output." });
    if (done) done(NO);
    return;
  }
  slot.stream = stream;
  CGDirectDisplayID displayID = slot.displayID;
  [stream startCaptureWithCompletionHandler:^(NSError *startError) {
    if (startError) {
      liveEmit(@{ @"ev": @"error", @"code": @"display_stream_failed", @"displayId": @(displayID),
                  @"error": startError.localizedDescription ?: @"Could not start the screen stream." });
    }
    if (done) done(startError == nil);
  }];
}

- (void)startWithContent:(SCShareableContent *)content {
  NSArray<SCDisplay *> *displays = [self wantedDisplays:content];
  if (!displays.count) {
    liveEmit(@{ @"ev": @"error", @"code": @"no_display", @"error": @"No display to capture." });
    return;
  }
  _excluded = [self excludedApplications:content];
  for (SCDisplay *display in displays) _slots[@(display.displayID)] = [self slotForDisplay:display];
  GlideDisplaySlot *first = [self orderedSlots].firstObject;
  double right = 0;
  for (GlideDisplaySlot *slot in _slots.allValues) right = fmax(right, CGRectGetMaxX(slot.bounds));
  for (int index = 0; self.allDisplays && first && index < self.debugExtra; index += 1) {
    GlideDisplaySlot *fake = [[GlideDisplaySlot alloc] init];
    fake.owner = self;
    fake.mirrorOf = first;
    fake.displayID = 0x7E000001u + (uint32_t)index;
    fake.bounds = CGRectMake(right + first.bounds.size.width * index, 0, first.bounds.size.width, first.bounds.size.height);
    fake.scale = first.scale;
    fake.running = YES;
    _slots[@(fake.displayID)] = fake;
  }
  [self sizePicture];
  dispatch_group_t group = dispatch_group_create();
  for (GlideDisplaySlot *slot in [self orderedSlots]) {
    if (slot.mirrorOf) continue;
    dispatch_group_enter(group);
    [self startSlot:slot done:^(BOOL ok) {
      dispatch_async(self->_framesQueue, ^{
        if (ok) { self->_startedStreams += 1; slot.running = YES; }
        dispatch_group_leave(group);
      });
    }];
  }
  dispatch_group_notify(group, _framesQueue, ^{
    if (!self->_startedStreams) {
      liveEmit(@{ @"ev": @"error", @"code": @"stream_start", @"error": @"Could not start the screen stream for any display." });
      return;
    }
    self->_started = YES;
    GlideDisplaySlot *main = nil;
    CGDirectDisplayID pointer = 0;
    NSArray<GlideRegion *> *regions = [self regionsMain:&main pointer:&pointer];
    NSMutableArray *list = [NSMutableArray array];
    for (GlideDisplaySlot *slot in [self orderedSlots]) [list addObject:displayJSON(slot.displayID, slot.bounds, slot.scale)];
    liveEmit(@{
      @"ev": @"started",
      @"display": main ? displayJSON(main.displayID, main.bounds, main.scale) : @{},
      @"picture": @{ @"w": @(self->_pictureW), @"h": @(self->_pictureH) },
      @"fps": @(self.fps),
      @"mode": self.allDisplays ? @"all" : @"one",
      @"displays": list,
      @"main": @(main.displayID),
      @"layout": [self layoutJSON:regions pointer:pointer],
      @"selfExcluded": @(self->_selfExcluded),
    });
    self->_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self->_framesQueue);
    dispatch_source_set_timer(self->_timer, dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), 250 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
    __weak GlideLiveCapture *weakSelf = self;
    dispatch_source_set_event_handler(self->_timer, ^{ [weakSelf compositeIfNeeded:liveNow()]; });
    dispatch_resume(self->_timer);
    [self compositeIfNeeded:liveNow()];
  });
}

// The main display: the pinned one, else the one under the pointer (all
// mode), else the last main. Frames queue.
- (NSArray<GlideRegion *> *)regionsMain:(GlideDisplaySlot **)mainOut pointer:(CGDirectDisplayID *)pointerOut {
  NSArray<GlideDisplaySlot *> *slots = [self orderedSlots];
  CGDirectDisplayID pointer = displayUnderPointer();
  if (pointerOut) *pointerOut = pointer;
  if (!slots.count) { if (mainOut) *mainOut = nil; return @[]; }
  GlideDisplaySlot *main = nil;
  uint32_t pinned = atomic_load(&gFocusDisplay);
  if (pinned) main = _slots[@(pinned)];
  if (!main && self.allDisplays && pointer) main = _slots[@(pointer)];
  if (!main && _lastMain) main = _slots[@(_lastMain)];
  if (!main) main = slots.firstObject;
  if (main.displayID != _lastMain) _mainSince = liveNow();
  _lastMain = main.displayID;
  if (mainOut) *mainOut = main;
  double width = (double)_pictureW, height = (double)_pictureH;
  double strip = [self stripWidthFor:slots.count];
  NSMutableArray<GlideRegion *> *regions = [NSMutableArray array];
  GlideRegion *mainRegion = [[GlideRegion alloc] init];
  mainRegion.slot = main;
  mainRegion.main = YES;
  mainRegion.rect = liveFit(main.bounds.size, CGRectMake(0, 0, width - strip, height));
  [regions addObject:mainRegion];
  NSUInteger others = slots.count - 1;
  if (others) {
    double cellW = strip - 2 * kThumbPad;
    double cellH = fmax(8, floor((height - kThumbPad * (others + 1)) / others));
    double y = kThumbPad;
    for (GlideDisplaySlot *slot in slots) {
      if (slot == main) continue;
      CGRect fit = liveFit(slot.bounds.size, CGRectMake(width - strip + kThumbPad, 0, cellW, cellH));
      GlideRegion *region = [[GlideRegion alloc] init];
      region.slot = slot;
      region.rect = CGRectMake(fit.origin.x, y, fit.size.width, fit.size.height);
      y += fit.size.height + kThumbPad;
      [regions addObject:region];
    }
  }
  return regions;
}

- (NSArray *)layoutJSON:(NSArray<GlideRegion *> *)regions pointer:(CGDirectDisplayID)pointer {
  NSMutableArray *list = [NSMutableArray array];
  for (GlideRegion *region in regions) {
    [list addObject:@{
      @"displayId": @(region.slot.displayID),
      @"kind": region.main ? @"main" : @"thumb",
      @"rect": rectJSON(region.rect),
      @"bounds": rectJSON(region.slot.bounds),
      @"stale": @([region.slot stale]),
      @"pointer": @((BOOL)(region.slot.displayID == pointer)),
    }];
  }
  return list;
}

- (NSString *)layoutKey:(NSArray<GlideRegion *> *)regions pointer:(CGDirectDisplayID)pointer {
  NSMutableString *key = [NSMutableString stringWithFormat:@"p%u", pointer];
  for (GlideRegion *region in regions) {
    CGRect b = region.slot.bounds;
    [key appendFormat:@"|%u%@%.0f,%.0f,%.0f,%.0f%@", region.slot.displayID, region.main ? @"m" : @"t",
      b.origin.x, b.origin.y, b.size.width, b.size.height, [region.slot stale] ? @"s" : @""];
  }
  return key;
}

- (void)drawRegions:(NSArray<GlideRegion *> *)regions pointer:(CGDirectDisplayID)pointer {
  double width = (double)_pictureW, height = (double)_pictureH;
  if (!_context) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    _context = CGBitmapContextCreate(NULL, _pictureW, _pictureH, 8, 0, space, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (!_context) return;
  }
  CGContextRef context = _context;
  CGContextSetRGBFillColor(context, 0, 0, 0, 1);
  CGContextFillRect(context, CGRectMake(0, 0, width, height));
  double strip = [self stripWidthFor:regions.count];
  if (strip > 0) {
    CGContextSetRGBFillColor(context, 0.08, 0.08, 0.09, 1);
    CGContextFillRect(context, CGRectMake(width - strip, 0, strip, height));
  }
  for (GlideRegion *region in regions) {
    CGRect rect = region.rect;
    CGRect flipped = CGRectMake(rect.origin.x, height - rect.origin.y - rect.size.height, rect.size.width, rect.size.height);
    CGImageRef image = [region.slot image];
    if (image) {
      CGContextSetInterpolationQuality(context, kCGInterpolationMedium);
      CGContextDrawImage(context, flipped, image);
    } else {
      CGContextSetRGBFillColor(context, 0.16, 0.16, 0.17, 1);
      CGContextFillRect(context, flipped);
    }
    if (!region.main) {
      CGContextSetLineWidth(context, 1);
      CGContextSetRGBStrokeColor(context, 1, 1, 1, 0.55);
      CGContextStrokeRect(context, CGRectInset(flipped, 0.5, 0.5));
      if (region.slot.displayID == pointer) {
        CGContextSetLineWidth(context, 2);
        CGContextSetRGBStrokeColor(context, 1, 0.23, 0.19, 1);
        CGContextStrokeRect(context, CGRectInset(flipped, 1, 1));
      }
    }
  }
}

- (void)slotDidSample:(GlideDisplaySlot *)slot at:(double)now {
  _sampleSinceEmit = YES;
  [self compositeIfNeeded:now];
}

- (void)slotStopped:(GlideDisplaySlot *)slot error:(NSError *)error {
  slot.running = NO;
  liveEmit(@{ @"ev": @"error", @"code": @"stream_stopped", @"displayId": @(slot.displayID),
              @"error": error.localizedDescription ?: @"The screen stream stopped." });
  [self compositeIfNeeded:liveNow()];
}

// Frames queue. Composites when a display's picture changed, the layout
// changed (main display, pointer display, displays, stale) or a heartbeat
// is due; emits only when the composite itself changed (or layout/heartbeat).
- (void)compositeIfNeeded:(double)now {
  if (!_started) return;
  if (_encoding) { _pending = YES; return; }
  GlideDisplaySlot *main = nil;
  CGDirectDisplayID pointer = 0;
  NSArray<GlideRegion *> *regions = [self regionsMain:&main pointer:&pointer];
  if (!regions.count) return;
  // A main display without a picture yet (start, or just switched to it):
  // wait for its first frame rather than send a blank one, for up to 1 s.
  if (![main image] && now - _mainSince < 1.0) return;
  NSString *key = [self layoutKey:regions pointer:pointer];
  BOOL layoutChanged = ![key isEqualToString:_lastLayoutKey];
  BOOL dirty = NO;
  for (GlideDisplaySlot *slot in _slots.allValues) dirty = dirty || slot.dirty || (slot.mirrorOf && slot.mirrorOf.dirty);
  BOOL heartbeatDue = _sampleSinceEmit && now - _lastEmit >= self.heartbeat;
  if (!dirty && !layoutChanged && !heartbeatDue) return;
  double minInterval = 0.9 / self.fps;
  if (now - _lastEmit < minInterval) {
    if (!_scheduled) {
      _scheduled = YES;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((minInterval - (now - _lastEmit)) * NSEC_PER_SEC) + NSEC_PER_MSEC), _framesQueue, ^{
        self->_scheduled = NO;
        [self compositeIfNeeded:liveNow()];
      });
    }
    return;
  }
  for (GlideDisplaySlot *slot in _slots.allValues) slot.dirty = NO;
  [self drawRegions:regions pointer:pointer];
  if (!_context) return;
  uint8_t next[kThumbW * kThumbH];
  liveLumaGrid(CGBitmapContextGetData(_context), _pictureW, _pictureH, CGBitmapContextGetBytesPerRow(_context), next);
  double change = _hasThumb ? (double)liveGridChanged(_thumb, next) / (kThumbW * kThumbH) : 1;
  memcpy(_thumb, next, sizeof(next));
  _hasThumb = YES;
  // The pointer is in the picture. Where it was and is does not count, unless it
  // stayed put: then what changed under it is the app's doing (a checkbox).
  CGPoint arrow = CGPointMake(-1000, -1000);
  for (GlideRegion *region in regions) {
    if (!region.main || region.slot.bounds.size.width <= 0) continue;
    CGPoint at = liveCursor();
    arrow.x = region.rect.origin.x + (at.x - region.slot.bounds.origin.x) * region.rect.size.width / region.slot.bounds.size.width;
    arrow.y = region.rect.origin.y + (at.y - region.slot.bounds.origin.y) * region.rect.size.height / region.slot.bounds.size.height;
  }
  BOOL moved = hypot(arrow.x - _lastPointer.x, arrow.y - _lastPointer.y) > 1;
  CGRect arrows[2] = { CGRectMake(arrow.x - 8, arrow.y - 8, 28, 32), CGRectMake(_lastPointer.x - 8, _lastPointer.y - 8, 28, 32) };
  _lastPointer = arrow;
  if (!_plane) _plane = [[GlideLivePlane alloc] init];
  GlideLiveDiff diff = [_plane diff:CGBitmapContextGetData(_context) width:_pictureW height:_pictureH stride:CGBitmapContextGetBytesPerRow(_context) without:moved ? arrows : NULL];
  BOOL caret = liveIsCaret(diff);
  if (change <= 0 && !moved && (diff.pixels == 0 || caret) && !layoutChanged && !heartbeatDue) return;
  NSDictionary *spot = diff.pixels > 0 && !caret ? @{ @"x": @(diff.minX), @"y": @(diff.minY), @"w": @(diff.maxX - diff.minX + 1), @"h": @(diff.maxY - diff.minY + 1), @"pixels": @(diff.pixels) } : nil;
  CGImageRef image = CGBitmapContextCreateImage(_context);
  if (!image) return;
  _lastEmit = now;
  _sampleSinceEmit = NO;
  _lastLayoutKey = key;
  unsigned long long seq = ++_seq;
  CGPoint cursor = liveCursor();
  NSArray *layout = [self layoutJSON:regions pointer:pointer];
  CGDirectDisplayID mainID = main.displayID;
  size_t width = _pictureW, height = _pictureH;
  double quality = self.quality;
  NSString *path = [self.directory stringByAppendingPathComponent:[NSString stringWithFormat:@"frame-%llu.jpg", seq % 12]];
  _encoding = YES;
  dispatch_async(_encodeQueue, ^{
    NSString *temp = [path stringByAppendingString:@".tmp"];
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:temp], CFSTR("public.jpeg"), 1, NULL);
    BOOL written = NO;
    if (destination) {
      NSDictionary *options = @{ (__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @(quality) };
      CGImageDestinationAddImage(destination, image, (__bridge CFDictionaryRef)options);
      written = CGImageDestinationFinalize(destination);
      CFRelease(destination);
    }
    CGImageRelease(image);
    if (written && rename(temp.fileSystemRepresentation, path.fileSystemRepresentation) == 0) {
      liveEmit(@{
        @"ev": @"frame", @"seq": @(seq), @"path": path, @"t": @(now), @"w": @(width), @"h": @(height),
        @"change": @(change), @"spot": spot ?: NSNull.null, @"encodeMs": @((liveNow() - now) * 1000.0),
        @"cursor": @{ @"x": @(cursor.x), @"y": @(cursor.y) },
        @"main": @(mainID), @"layout": layout,
      });
    }
    dispatch_async(self->_framesQueue, ^{
      self->_encoding = NO;
      if (self->_pending) {
        self->_pending = NO;
        [self compositeIfNeeded:liveNow()];
      }
    });
  });
}

- (void)focus:(CGDirectDisplayID)displayID reply:(id)requestId {
  dispatch_async(_framesQueue, ^{
    if (!self.allDisplays) {
      liveReply(requestId, NO, @"single_display", @"Capture was started with displays \"one\"; start with displays \"all\" to switch displays.", nil);
      return;
    }
    if (displayID && !self->_slots[@(displayID)]) {
      liveReply(requestId, NO, @"unknown_display", [NSString stringWithFormat:@"Display %u is not being captured.", displayID], nil);
      return;
    }
    atomic_store(&gFocusDisplay, displayID);
    GlideDisplaySlot *main = nil;
    [self regionsMain:&main pointer:NULL];
    [self compositeIfNeeded:liveNow()];
    liveReply(requestId, YES, nil, nil, @{ @"main": @(main.displayID), @"pinned": @((BOOL)(displayID != 0)) });
  });
}

// A private app started after the pictures did: no picture leaves until its windows are out of them.
- (void)shutOut:(NSRunningApplication *)app {
  for (SCRunningApplication *known in _excluded) if (known.processID == app.processIdentifier) return;
  [self shutOut:app turn:0];
}
- (void)shutOut:(NSRunningApplication *)app turn:(int)turn {
  static NSMutableSet<NSNumber *> *coming; // main queue only
  if (!coming) coming = [NSMutableSet set];
  [coming addObject:@(app.processIdentifier)];
  atomic_store(&gHoldFrames, 1);
  if (app.terminated || turn > 40) { [coming removeObject:@(app.processIdentifier)]; if (!coming.count) atomic_store(&gHoldFrames, 0); return; }
  [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:NO completionHandler:^(SCShareableContent *content, NSError *error) {
    (void)error;
    dispatch_async(self->_framesQueue, ^{
      if (content) self->_excluded = [self excludedApplications:content];
      dispatch_group_t all = dispatch_group_create();
      __block BOOL fine = NO; // it has to be in the list, or its windows are not left out
      for (SCRunningApplication *known in self->_excluded) if (content && known.processID == app.processIdentifier) fine = YES;
      for (GlideDisplaySlot *slot in self->_slots.allValues) {
        if (slot.mirrorOf || !slot.stream) continue;
        dispatch_group_enter(all);
        SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:slot.display excludingApplications:self->_excluded ?: @[] exceptingWindows:@[]];
        [slot.stream updateContentFilter:filter completionHandler:^(NSError *problem) { if (problem) fine = NO; dispatch_group_leave(all); }];
        if (self->_movie && slot.displayID == CGMainDisplayID()) [self->_movie.stream updateContentFilter:filter completionHandler:^(NSError *problem) { (void)problem; }];
      }
      dispatch_group_notify(all, dispatch_get_main_queue(), ^{
        if (fine) { [coming removeObject:@(app.processIdentifier)]; if (!coming.count) atomic_store(&gHoldFrames, 0); }
        else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ [self shutOut:app turn:turn + 1]; });
      });
    });
  }];
}

- (void)refreshDisplays {
  [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES completionHandler:^(SCShareableContent *content, NSError *error) {
    if (!content) {
      liveEmit(@{ @"ev": @"error", @"code": @"display_refresh", @"error": error.localizedDescription ?: @"Could not list the displays again." });
      return;
    }
    dispatch_async(self->_framesQueue, ^{ [self applyContent:content]; });
  }];
}

// Frames queue: streams for new displays, none for removed ones, new
// bounds and stream sizes for changed ones. The picture size stays.
- (void)applyContent:(SCShareableContent *)content {
  if (!_started) return;
  NSArray<SCDisplay *> *wanted = [self wantedDisplays:content];
  NSMutableSet<NSNumber *> *present = [NSMutableSet set];
  NSMutableArray<GlideDisplaySlot *> *added = [NSMutableArray array];
  _excluded = [self excludedApplications:content];
  for (SCDisplay *display in wanted) {
    [present addObject:@(display.displayID)];
    GlideDisplaySlot *slot = _slots[@(display.displayID)];
    if (!slot) {
      slot = [self slotForDisplay:display];
      _slots[@(display.displayID)] = slot;
      [added addObject:slot];
      continue;
    }
    slot.display = display;
    slot.bounds = CGDisplayBounds(display.displayID);
    slot.scale = liveLegacyScale(display.displayID, slot.bounds);
  }
  for (GlideDisplaySlot *slot in [_slots.allValues copy]) {
    BOOL gone = slot.mirrorOf ? ![present containsObject:@(slot.mirrorOf.displayID)] : ![present containsObject:@(slot.displayID)];
    if (!gone) continue;
    if (slot.stream) [slot.stream stopCaptureWithCompletionHandler:^(NSError *stopError) { (void)stopError; }];
    [_slots removeObjectForKey:@(slot.displayID)];
    uint32_t expected = slot.displayID;
    atomic_compare_exchange_strong(&gFocusDisplay, &expected, 0);
    if (!slot.mirrorOf) liveEmit(@{ @"ev": @"error", @"code": @"display_removed", @"displayId": @(slot.displayID), @"error": @"A display was disconnected." });
  }
  for (GlideDisplaySlot *slot in _slots.allValues) {
    if (slot.mirrorOf || !slot.stream || !slot.config || [added containsObject:slot]) continue;
    CGSize size = [self streamSizeFor:slot];
    if ((size_t)size.width == slot.config.width && (size_t)size.height == slot.config.height) continue;
    slot.config.width = (size_t)size.width;
    slot.config.height = (size_t)size.height;
    [slot.stream updateConfiguration:slot.config completionHandler:^(NSError *updateError) { (void)updateError; }];
  }
  for (GlideDisplaySlot *slot in added) {
    [self startSlot:slot done:^(BOOL ok) {
      dispatch_async(self->_framesQueue, ^{
        if (ok) slot.running = YES;
        [self compositeIfNeeded:liveNow()];
      });
    }];
  }
  [self compositeIfNeeded:liveNow()];
}

// A sharp picture of one area, at the display's own pixels: the stream's
// picture is too small for fine print. Desktop points.
// A sharp picture of one area (desktop points), without this program's own windows.
- (void)sharp:(CGRect)area maxEdge:(double)maxEdge done:(void (^)(CGImageRef image, CGRect part, NSString *code, NSString *error))done {
  if (@available(macOS 14.0, *)) {} else { done(NULL, CGRectNull, @"unsupported", @"A close look needs macOS 14 or later."); return; }
  if (atomic_load(&gHoldFrames)) { done(NULL, CGRectNull, @"private_app", @"A private app is opening. Try again in a moment."); return; }
  dispatch_async(_framesQueue, ^{
    GlideDisplaySlot *hit = nil;
    CGRect part = CGRectNull;
    for (GlideDisplaySlot *slot in self->_slots.allValues) {
      if (slot.mirrorOf || !slot.display) continue;
      CGRect common = CGRectIntersection(slot.bounds, area);
      if (!CGRectIsNull(common) && common.size.width * common.size.height > (CGRectIsNull(part) ? 0 : part.size.width * part.size.height)) { hit = slot; part = common; }
    }
    if (!hit || part.size.width < 4 || part.size.height < 4) { done(NULL, CGRectNull, @"off_display", @"That area is outside every display."); return; }
    if (@available(macOS 14.0, *)) {
      SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:hit.display excludingApplications:self->_excluded ?: @[] exceptingWindows:@[]];
      double scale = inkBackingScale(hit.displayID, hit.bounds);
      double factor = fmin(scale, maxEdge / fmax(part.size.width, part.size.height));
      // A tiny area is enlarged, so a small word fills enough of the picture.
      if (fmax(part.size.width, part.size.height) * factor < 480) factor = 480 / fmax(part.size.width, part.size.height);
      SCStreamConfiguration *config = [[SCStreamConfiguration alloc] init];
      config.sourceRect = CGRectMake(part.origin.x - hit.bounds.origin.x, part.origin.y - hit.bounds.origin.y, part.size.width, part.size.height);
      config.width = (size_t)llround(part.size.width * factor);
      config.height = (size_t)llround(part.size.height * factor);
      config.showsCursor = NO;
      config.scalesToFit = YES;
      config.colorSpaceName = kCGColorSpaceSRGB;
      [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:^(CGImageRef image, NSError *error) {
        done(image, part, image ? nil : @"capture_failed", image ? nil : error.localizedDescription ?: @"Could not take the close look.");
      }];
    }
  });
}

- (void)zoom:(CGRect)area maxEdge:(double)maxEdge reply:(id)requestId {
  static unsigned long long serial = 0;
  NSString *path = [self.directory stringByAppendingPathComponent:[NSString stringWithFormat:@"zoom-%llu.jpg", ++serial % 4]];
  [self sharp:area maxEdge:maxEdge done:^(CGImageRef image, CGRect part, NSString *code, NSString *error) {
    BOOL written = NO;
    if (image) {
      CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], CFSTR("public.jpeg"), 1, NULL);
      if (destination) {
        CGImageDestinationAddImage(destination, image, (__bridge CFDictionaryRef)@{ (__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @0.8 });
        written = CGImageDestinationFinalize(destination);
        CFRelease(destination);
      }
    }
    if (written) {
      NSMutableDictionary *extra = [@{ @"path": path, @"w": @(CGImageGetWidth(image)), @"h": @(CGImageGetHeight(image)), @"area": rectJSON(part) } mutableCopy];
      [extra addEntriesFromDictionary:mostColour(image)];
      liveReply(requestId, YES, nil, nil, extra);
    }
    else liveReply(requestId, NO, code ?: @"capture_failed", error ?: @"Could not take the close look.", nil);
  }];
}

// The words written in an area, and exactly where the wanted ones are.
- (void)words:(CGRect)area find:(NSString *)wanted reply:(id)requestId {
  [self sharp:area maxEdge:2400 done:^(CGImageRef image, CGRect part, NSString *code, NSString *error) {
    if (!image) { liveReply(requestId, NO, code, error, nil); return; }
    CGImageRetain(image);
    dispatch_async(gReadQueue, ^{
      @autoreleasepool { liveReply(requestId, YES, nil, nil, @{ @"lines": readWords(image, part, wanted), @"area": rectJSON(part) }); }
      CGImageRelease(image);
    });
  }];
}

// ---- movie of the main display

- (void)record:(NSDictionary *)request {
  id requestId = request[@"id"];
  NSString *path = [request[@"path"] isKindOfClass:[NSString class]] ? request[@"path"] : nil;
  if (@available(macOS 15.0, *)) {} else { liveReply(requestId, NO, @"unsupported", @"Recording needs macOS 15 or later.", nil); return; }
  if (!path.length) { liveReply(requestId, NO, @"usage", @"record needs a path.", nil); return; }
  dispatch_async(_framesQueue, ^{
    if (self->_movie) { liveReply(requestId, NO, @"already_recording", @"A recording is running.", nil); return; }
    GlideDisplaySlot *main = nil;
    [self regionsMain:&main pointer:NULL];
    if (main.mirrorOf) main = main.mirrorOf;
    if (!main.display) { liveReply(requestId, NO, @"no_display", @"No display to record.", nil); return; }
    if (@available(macOS 15.0, *)) {
      GlideMovie *movie = [[GlideMovie alloc] init];
      NSError *error = nil;
      SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:main.display excludingApplications:self->_excluded ?: @[] exceptingWindows:@[]];
      double factor = fmin(inkBackingScale(main.displayID, main.bounds), 1920 / fmax(main.bounds.size.width, main.bounds.size.height));
      SCStreamConfiguration *config = [[SCStreamConfiguration alloc] init];
      config.width = (size_t)llround(main.bounds.size.width * factor) & ~(size_t)1;
      config.height = (size_t)llround(main.bounds.size.height * factor) & ~(size_t)1;
      config.minimumFrameInterval = CMTimeMake(1, 30);
      config.showsCursor = YES;
      config.capturesAudio = [request[@"audio"] isKindOfClass:[NSNumber class]] && [request[@"audio"] boolValue];
      config.captureMicrophone = [request[@"mic"] isKindOfClass:[NSNumber class]] && [request[@"mic"] boolValue];
      SCRecordingOutputConfiguration *output = [[SCRecordingOutputConfiguration alloc] init];
      output.outputURL = [NSURL fileURLWithPath:path];
      output.videoCodecType = AVVideoCodecTypeH264;
      output.outputFileType = AVFileTypeMPEG4;
      movie.output = [[SCRecordingOutput alloc] initWithConfiguration:output delegate:movie];
      movie.stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:movie];
      movie.path = path;
      if (![movie.stream addRecordingOutput:movie.output error:&error]) { liveReply(requestId, NO, @"record_failed", error.localizedDescription ?: @"Could not start the recording.", nil); return; }
      self->_movie = movie;
      [movie.stream startCaptureWithCompletionHandler:^(NSError *startError) {
        if (startError) {
          dispatch_async(self->_framesQueue, ^{ if (self->_movie == movie) self->_movie = nil; });
          liveReply(requestId, NO, @"record_failed", startError.localizedDescription, nil);
        } else liveReply(requestId, YES, nil, nil, @{ @"path": path });
      }];
    }
  });
}

- (void)stopRecording:(id)requestId {
  dispatch_async(_framesQueue, ^{
    GlideMovie *movie = self->_movie;
    self->_movie = nil;
    if (!movie) { liveReply(requestId, NO, @"not_recording", @"No recording is running.", nil); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
      BOOL ok = [movie finishWithin:5];
      liveReply(requestId, ok, ok ? nil : @"record_failed", ok ? nil : (movie.failure ?: @"The movie did not finish in time."), @{ @"path": movie.path });
    });
  });
}

- (void)stopAllWithin:(double)seconds {
  __block NSMutableArray<SCStream *> *streams = [NSMutableArray array];
  __block GlideMovie *movie = nil;
  dispatch_sync(_framesQueue, ^{ movie = self->_movie; self->_movie = nil; });
  [movie finishWithin:4];
  dispatch_sync(_framesQueue, ^{
    if (self->_timer) { dispatch_source_cancel(self->_timer); self->_timer = nil; }
    for (GlideDisplaySlot *slot in self->_slots.allValues) if (slot.stream) [streams addObject:slot.stream];
  });
  dispatch_group_t group = dispatch_group_create();
  for (SCStream *stream in streams) {
    dispatch_group_enter(group);
    [stream stopCaptureWithCompletionHandler:^(NSError *error) { (void)error; dispatch_group_leave(group); }];
  }
  dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)));
}
@end

static GlideLiveCapture *gCapture = nil;
static void shutOutPrivate(NSRunningApplication *app) { [gCapture shutOut:app]; }

// ---------------------------------------------------------------- ink overlay
//
// One borderless, transparent, click-through window per display, above
// everything, with sharingType none (and its app excluded from the capture
// filter) so the model never sees what is drawn. Main thread only. Layer
// coordinates are the window's own (origin bottom-left); global desktop
// points (origin top-left) are converted per display.

typedef struct { double r, g, b, a; } InkRGBA;

static const InkRGBA kInkDefault = { 1.0, 0.839, 0.039, 1.0 };    // #ffd60a, like the pointer
// Yellow: the bright colour that stays most distinct from what screens show,
// for colour-blind eyes too. Its black rim carries it on white pages.
static const InkRGBA kCursorDefault = { 1.0, 0.839, 0.039, 1.0 }; // #ffd60a

static id inkCG(InkRGBA color, double alpha) {
  return (__bridge_transfer id)CGColorCreateSRGB(color.r, color.g, color.b, color.a * alpha);
}

static int inkHexDigit(unichar ch) {
  if (ch >= '0' && ch <= '9') return ch - '0';
  if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
  if (ch >= 'A' && ch <= 'F') return ch - 'A' + 10;
  return -1;
}

static BOOL inkParseColor(id value, InkRGBA *out) {
  if (![value isKindOfClass:[NSString class]]) return NO;
  NSString *text = [[(NSString *)value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
  if ([text hasPrefix:@"#"]) {
    NSString *hex = [text substringFromIndex:1];
    NSUInteger length = hex.length;
    if (length != 3 && length != 4 && length != 6 && length != 8) return NO;
    int digits[8];
    for (NSUInteger index = 0; index < length; index += 1) {
      digits[index] = inkHexDigit([hex characterAtIndex:index]);
      if (digits[index] < 0) return NO;
    }
    InkRGBA color;
    if (length <= 4) {
      color = (InkRGBA){ digits[0] / 15.0, digits[1] / 15.0, digits[2] / 15.0, length == 4 ? digits[3] / 15.0 : 1.0 };
    } else {
      color = (InkRGBA){ (digits[0] * 16 + digits[1]) / 255.0, (digits[2] * 16 + digits[3]) / 255.0, (digits[4] * 16 + digits[5]) / 255.0,
                         length == 8 ? (digits[6] * 16 + digits[7]) / 255.0 : 1.0 };
    }
    if (out) *out = color;
    return YES;
  }
  static NSDictionary<NSString *, NSString *> *names;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    names = @{
      @"red": @"#ff3b30", @"orange": @"#ff9500", @"yellow": @"#ffcc00", @"green": @"#34c759", @"mint": @"#00c7be",
      @"teal": @"#30b0c7", @"cyan": @"#32ade6", @"blue": @"#0a84ff", @"indigo": @"#5e5ce6", @"purple": @"#af52de",
      @"violet": @"#7c5cff", @"accent": @"#ffd60a", @"pink": @"#ff2d55", @"magenta": @"#ff00ff", @"brown": @"#a2845e",
      @"white": @"#ffffff", @"black": @"#000000", @"gray": @"#8e8e93", @"grey": @"#8e8e93",
    };
  });
  NSString *mapped = names[text];
  return mapped ? inkParseColor(mapped, out) : NO;
}

@interface GlideOverlay : NSObject
@property(nonatomic) CGDirectDisplayID displayID;
@property(nonatomic) CGRect bounds;           // desktop points
@property(nonatomic) double scale;            // backing pixels per point
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) CALayer *root;
@property(nonatomic, strong) CALayer *ink;
@property(nonatomic, strong) NSView *notes;       // glass labels, above the ink
@property(nonatomic, strong) CALayer *top;        // the pointer, above everything
@property(nonatomic, strong) NSArray *review;     // the layers and the card of a question
@property(nonatomic, strong) CAShapeLayer *cursor;
@end
@implementation GlideOverlay
@end

static NSMutableDictionary<NSNumber *, GlideOverlay *> *gOverlays;
static NSMutableDictionary<NSString *, NSDictionary *> *gInkSpecs;
static NSMutableArray<NSString *> *gInkOrder;
static NSMutableDictionary<NSString *, NSArray *> *gInkLayers; // layers, and views for the glass labels
static unsigned long gInkAuto = 0;
static atomic_bool gCursorEnabled = false;
static atomic_bool gCursorTold = false;     // the app that started this one draws the pointer itself
static atomic_bool gCursorMovePending = false;
static _Atomic(double) gCursorX = 0;
static _Atomic(double) gCursorY = 0;
static InkRGBA gCursorColor = { 1.0, 0.839, 0.039, 1.0 };
static BOOL gCursorShown = NO;
static CGDirectDisplayID gCursorDisplay = 0;
static dispatch_source_t gCursorTimer = nil;
static unsigned long long gReviewShown = 0;

static CGPoint inkLocal(GlideOverlay *overlay, double x, double y) {
  return CGPointMake(x - overlay.bounds.origin.x, overlay.bounds.size.height - (y - overlay.bounds.origin.y));
}

static GlideOverlay *inkOverlayAt(CGPoint point) {
  for (GlideOverlay *overlay in gOverlays.allValues) if (CGRectContainsPoint(overlay.bounds, point)) return overlay;
  return nil;
}

static double inkBackingScale(CGDirectDisplayID displayID, CGRect bounds) {
  double scale = 1;
  CGDisplayModeRef mode = CGDisplayCopyDisplayMode(displayID);
  if (mode) {
    if (bounds.size.width > 0) scale = fmax(1, (double)CGDisplayModeGetPixelWidth(mode) / bounds.size.width);
    CGDisplayModeRelease(mode);
  }
  return scale;
}

// The agent's own pointer: a tail-less arrowhead whose tip is the hotspot.
// From outside in: a white line, a black rim and the coloured face, so one of
// them stands out on any background.
static CGPathRef inkCursorPath(double pad, double size, double height) CF_RETURNS_RETAINED {
  static const double outline[][2] = { {0, 0}, {4.7, 16.4}, {8.4, 10.6}, {15.4, 9.6} };
  CGMutablePathRef path = CGPathCreateMutable();
  for (size_t index = 0; index < sizeof(outline) / sizeof(outline[0]); index += 1) {
    double x = pad + outline[index][0] * size, y = height - (pad + outline[index][1] * size);
    if (index == 0) CGPathMoveToPoint(path, NULL, x, y); else CGPathAddLineToPoint(path, NULL, x, y);
  }
  CGPathCloseSubpath(path);
  return path;
}

static void inkTintCursor(CAShapeLayer *cursor, InkRGBA color) {
  CAGradientLayer *face = (CAGradientLayer *)cursor.sublayers.lastObject;
  InkRGBA light = { color.r + (1 - color.r) * 0.42, color.g + (1 - color.g) * 0.42, color.b + (1 - color.b) * 0.42, color.a };
  face.colors = @[ inkCG(light, 1), inkCG(color, 1) ];
}

static CAShapeLayer *inkMakeCursorLayer(void) {
  const double size = 1.35, pad = 5;
  double width = 15.4 * size + 2 * pad, height = 16.4 * size + 2 * pad;
  CGPathRef path = inkCursorPath(pad, size, height);
  CGRect box = CGRectMake(0, 0, width, height);
  CAShapeLayer *layer = [CAShapeLayer layer], *rim = [CAShapeLayer layer], *shape = [CAShapeLayer layer];
  layer.bounds = box;
  layer.anchorPoint = CGPointMake(pad / width, (height - pad) / height); // the tip
  for (CAShapeLayer *each in @[ layer, rim, shape ]) {
    each.path = path;
    each.lineJoin = kCALineJoinRound;
  }
  CGPathRelease(path);
  layer.fillColor = layer.strokeColor = (__bridge CGColorRef)inkCG((InkRGBA){ 1, 1, 1, 1 }, 1);
  layer.lineWidth = 6;
  rim.frame = box;
  rim.fillColor = rim.strokeColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0.04, 0.04, 0.05, 1 }, 1);
  rim.lineWidth = 3.6;
  shape.frame = box;
  CAGradientLayer *face = [CAGradientLayer layer];
  face.frame = box;
  face.startPoint = CGPointMake(0, 1);
  face.endPoint = CGPointMake(0.9, 0);
  face.mask = shape;
  layer.shadowColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0, 0, 0, 1 }, 1);
  layer.shadowOpacity = 0.4;
  layer.shadowRadius = 2;
  layer.shadowOffset = CGSizeMake(0, -1);
  layer.opacity = 0;
  [layer addSublayer:rim];
  [layer addSublayer:face];
  inkTintCursor(layer, gCursorColor);
  return layer;
}

static GlideOverlay *inkMakeOverlay(CGDirectDisplayID displayID) {
  GlideOverlay *overlay = [[GlideOverlay alloc] init];
  overlay.displayID = displayID;
  NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
  window.opaque = NO;
  window.backgroundColor = NSColor.clearColor;
  window.hasShadow = NO;
  window.ignoresMouseEvents = YES;
  window.level = NSScreenSaverWindowLevel;
  window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary
    | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
  window.sharingType = NSWindowSharingNone;
  window.releasedWhenClosed = NO;
  window.animationBehavior = NSWindowAnimationBehaviorNone;
  NSView *(^sheet)(CALayer *) = ^(CALayer *layer) {
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    if (layer) view.layer = layer; // layer-hosting: the layers in it are ours
    view.wantsLayer = YES;
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    return view;
  };
  NSView *content = sheet(nil);
  overlay.root = [CALayer layer];
  overlay.top = [CALayer layer];
  overlay.notes = sheet(nil);
  for (NSView *view in @[ sheet(overlay.root), overlay.notes, sheet(overlay.top) ]) [content addSubview:view];
  window.contentView = content;
  overlay.window = window;
  overlay.ink = [CALayer layer];
  [overlay.root addSublayer:overlay.ink];
  overlay.cursor = inkMakeCursorLayer();
  [overlay.top addSublayer:overlay.cursor];
  return overlay;
}

static void inkPlaceOverlay(GlideOverlay *overlay, CGRect bounds, double primaryHeight) {
  overlay.bounds = bounds;
  overlay.scale = inkBackingScale(overlay.displayID, bounds);
  NSRect frame = NSMakeRect(bounds.origin.x, primaryHeight - bounds.origin.y - bounds.size.height, bounds.size.width, bounds.size.height);
  [overlay.window setFrame:frame display:NO];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  overlay.root.frame = overlay.top.frame = CGRectMake(0, 0, bounds.size.width, bounds.size.height);
  overlay.ink.frame = overlay.root.bounds;
  overlay.root.contentsScale = overlay.scale;
  overlay.cursor.contentsScale = overlay.scale;
  for (CALayer *part in overlay.cursor.sublayers) part.contentsScale = part.mask.contentsScale = overlay.scale;
  [CATransaction commit];
  [overlay.window orderFrontRegardless];
}

static BOOL inkCalm(void) { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }

// A drawing leaves the way it came: it fades, a little smaller.
static void inkDetach(NSArray *parts, BOOL gently) {
  for (id part in parts) {
    BOOL view = [part isKindOfClass:[NSView class]];
    CALayer *layer = view ? [(NSView *)part layer] : part;
    void (^gone)(void) = ^{ if (view) [(NSView *)part removeFromSuperview]; else [layer removeFromSuperlayer]; };
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (gently && !inkCalm()) {
      [CATransaction setCompletionBlock:gone];
      layer.opacity = 0;
      CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
      fade.fromValue = @1;
      fade.toValue = @0;
      fade.duration = 0.16;
      [layer addAnimation:fade forKey:@"out"];
    } else gone();
    [CATransaction commit];
  }
}

static void inkForget(NSString *drawId, BOOL gently) {
  inkDetach(gInkLayers[drawId], gently);
  [gInkLayers removeObjectForKey:drawId];
  [gInkSpecs removeObjectForKey:drawId];
  [gInkOrder removeObject:drawId];
}

static BOOL inkNumber(NSDictionary *spec, NSString *key, double *out) {
  id value = spec[key];
  if (![value isKindOfClass:[NSNumber class]]) return NO;
  double number = [value doubleValue];
  if (!isfinite(number) || fabs(number) > 1e6) return NO;
  *out = number;
  return YES;
}

static BOOL inkPoint(id value, CGPoint *out) {
  if ([value isKindOfClass:[NSArray class]] && [value count] >= 2) {
    id x = value[0], y = value[1];
    if (![x isKindOfClass:[NSNumber class]] || ![y isKindOfClass:[NSNumber class]]) return NO;
    *out = CGPointMake([x doubleValue], [y doubleValue]);
  } else if ([value isKindOfClass:[NSDictionary class]]) {
    double x = 0, y = 0;
    if (!inkNumber(value, @"x", &x) || !inkNumber(value, @"y", &y)) return NO;
    *out = CGPointMake(x, y);
  } else {
    return NO;
  }
  return isfinite(out->x) && isfinite(out->y) && fabs(out->x) < 1e6 && fabs(out->y) < 1e6;
}

static CGSize inkMeasure(NSString *text, NSFont *font, double maxWidth) {
  NSAttributedString *string = [[NSAttributedString alloc] initWithString:text attributes:@{ NSFontAttributeName: font }];
  NSRect rect = [string boundingRectWithSize:NSMakeSize(maxWidth, 4000) options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading];
  return CGSizeMake(ceil(rect.size.width) + 2, ceil(rect.size.height));
}

static CATextLayer *inkTextLayer(NSString *text, NSFont *font, InkRGBA color, CGRect frame, double scale) {
  CATextLayer *layer = [CATextLayer layer];
  layer.frame = frame;
  layer.string = text;
  layer.font = (__bridge CFTypeRef)font;
  layer.fontSize = font.pointSize;
  layer.foregroundColor = (__bridge CGColorRef)inkCG(color, 1);
  layer.wrapped = YES;
  layer.truncationMode = kCATruncationEnd;
  layer.alignmentMode = kCAAlignmentLeft;
  layer.contentsScale = scale;
  return layer;
}

// "Save [[sf:checkmark.circle]]": system symbols inside a label. nil when
// the text has none.
static NSAttributedString *inkSymbolText(NSString *text, NSFont *font, NSColor *tint) {
  if (![text containsString:@"[[sf:"]) return nil;
  NSRegularExpression *pattern = [NSRegularExpression regularExpressionWithPattern:@"\\[\\[sf:([a-zA-Z0-9.\\-]{1,60})\\]\\]" options:0 error:nil];
  NSDictionary *plain = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: tint };
  NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
  NSUInteger at = 0;
  for (NSTextCheckingResult *match in [pattern matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
    [out appendAttributedString:[[NSAttributedString alloc] initWithString:[text substringWithRange:NSMakeRange(at, match.range.location - at)] attributes:plain]];
    at = NSMaxRange(match.range);
    NSImage *symbol = [NSImage imageWithSystemSymbolName:[text substringWithRange:[match rangeAtIndex:1]] accessibilityDescription:nil];
    NSImageSymbolConfiguration *style = [[NSImageSymbolConfiguration configurationWithPointSize:font.pointSize weight:NSFontWeightSemibold]
      configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:tint]];
    symbol = [symbol imageWithSymbolConfiguration:style];
    if (!symbol) continue; // an unknown name leaves nothing behind
    NSTextAttachment *attachment = [[NSTextAttachment alloc] init];
    attachment.image = symbol;
    attachment.bounds = NSMakeRect(0, round(font.descender * 0.6), symbol.size.width, symbol.size.height);
    [out appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
  }
  [out appendAttributedString:[[NSAttributedString alloc] initWithString:[text substringFromIndex:at] attributes:plain]];
  return out;
}

static CALayer *inkRichLayer(NSAttributedString *text, CGRect frame, double scale) {
  CALayer *layer = [CALayer layer];
  layer.frame = frame;
  layer.contentsScale = scale;
  size_t width = (size_t)ceil(frame.size.width * scale), height = (size_t)ceil(frame.size.height * scale);
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(space);
  if (!context) return layer;
  CGContextScaleCTM(context, scale, scale);
  [NSGraphicsContext saveGraphicsState];
  NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
  [text drawWithRect:NSMakeRect(0, 0, frame.size.width, frame.size.height) options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading context:nil];
  [NSGraphicsContext restoreGraphicsState];
  CGImageRef image = CGBitmapContextCreateImage(context);
  CGContextRelease(context);
  layer.contents = (__bridge_transfer id)image;
  return layer;
}

static CASpringAnimation *inkSpring(NSString *key, id from, id to) {
  CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:key];
  spring.fromValue = from;
  spring.toValue = to;
  spring.mass = 1;
  spring.stiffness = 380;
  spring.damping = 26;
  spring.duration = spring.settlingDuration;
  return spring;
}

static void inkAnimateIn(CALayer *layer, BOOL stroke) {
  CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
  fade.fromValue = @0;
  fade.toValue = @1;
  fade.duration = stroke ? 0.1 : 0.16;
  [layer addAnimation:fade forKey:@"in"];
  if (inkCalm()) return;
  if (stroke) {
    CABasicAnimation *draw = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
    draw.fromValue = @0;
    draw.toValue = @1;
    draw.duration = 0.28;
    draw.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.3 :0 :0.2 :1];
    [layer addAnimation:draw forKey:@"draw"];
  } else [layer addAnimation:inkSpring(@"transform.scale", @0.86, @1) forKey:@"grow"];
}

// The same glass as Glide's own window: Liquid Glass from macOS 26, frosted before. dark: like
// the voice window (Glass in native/app/Look.swift), for white words.
static NSView *inkGlass(NSView *content, double radius, BOOL dark) {
  Class glass = NSClassFromString(@"NSGlassEffectView");
  if (glass) {
    NSView *view = [[glass alloc] initWithFrame:content.frame];
    [view setValue:@(radius) forKey:@"cornerRadius"];
    [view setValue:content forKey:@"contentView"];
    if (dark) [view setValue:@1 forKey:@"style"]; // clear
    [view setValue:dark ? [NSColor colorWithWhite:0 alpha:0.55] : [NSColor.windowBackgroundColor colorWithAlphaComponent:0.55] forKey:@"tintColor"];
    view.wantsLayer = YES;
    if (dark) {
      view.layer.cornerRadius = radius;
      view.layer.cornerCurve = kCACornerCurveContinuous;
      view.layer.borderWidth = 1;
      view.layer.borderColor = [NSColor colorWithWhite:1 alpha:0.16].CGColor;
    }
    return view;
  }
  NSVisualEffectView *view = [[NSVisualEffectView alloc] initWithFrame:content.frame];
  if (dark) view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  view.material = dark ? NSVisualEffectMaterialHUDWindow : NSVisualEffectMaterialPopover;
  view.state = NSVisualEffectStateActive;
  view.wantsLayer = YES;
  view.layer.cornerRadius = radius;
  view.layer.cornerCurve = kCACornerCurveContinuous;
  view.layer.masksToBounds = YES;
  [view addSubview:content];
  return view;
}

static NSTextField *inkWords(NSString *text, NSFont *font, NSColor *color, double wrap) {
  NSTextField *label = [NSTextField wrappingLabelWithString:text];
  label.font = font;
  label.textColor = color;
  label.selectable = NO;
  NSSize size = [label.cell cellSizeForBounds:NSMakeRect(0, 0, wrap, 4000)];
  label.frame = NSMakeRect(0, 0, ceil(size.width), ceil(size.height));
  return label;
}

// A number in a yellow disc, for a mark that is one of several.
static NSView *inkBadge(NSInteger number, InkRGBA color) {
  NSView *disc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 18, 18)];
  disc.wantsLayer = YES;
  disc.layer.cornerRadius = 9;
  disc.layer.backgroundColor = (__bridge CGColorRef)inkCG(color, 1);
  NSTextField *digit = [NSTextField labelWithString:[NSString stringWithFormat:@"%ld", (long)number]];
  digit.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightBold];
  digit.textColor = [NSColor colorWithWhite:0.07 alpha:1];
  [digit sizeToFit];
  digit.frameOrigin = NSMakePoint((18 - digit.frame.size.width) / 2, (18 - digit.frame.size.height) / 2);
  [disc addSubview:digit];
  return disc;
}

// Words on glass. The frame starts at 0, 0.
static NSView *inkNote(NSString *text, double size, double wrap, NSInteger number, InkRGBA color) {
  NSFont *font = [NSFont systemFontOfSize:size weight:NSFontWeightMedium];
  NSTextField *words = inkWords(text, font, NSColor.labelColor, wrap);
  NSAttributedString *rich = inkSymbolText(text, font, NSColor.labelColor);
  if (rich) {
    words.attributedStringValue = rich;
    NSSize fits = [words.cell cellSizeForBounds:NSMakeRect(0, 0, wrap, 4000)];
    words.frame = NSMakeRect(0, 0, ceil(fits.width), ceil(fits.height));
  }
  double padX = round(size * 0.86), padY = round(size * 0.57), lead = number > 0 ? 25 : 0;
  double height = fmax(words.frame.size.height + 2 * padY, 30);
  NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, words.frame.size.width + 2 * padX + lead - (lead ? 3 : 0), height)];
  words.frameOrigin = NSMakePoint(padX + lead - (lead ? 3 : 0), (height - words.frame.size.height) / 2);
  [content addSubview:words];
  if (number > 0) {
    NSView *badge = inkBadge(number, color);
    badge.frameOrigin = NSMakePoint(8, height - padY - 18 + 0.5);
    if (height <= 34) badge.frameOrigin = NSMakePoint(8, (height - 18) / 2);
    [content addSubview:badge];
  }
  return inkGlass(content, fmin(height / 2, 15), NO);
}

// Builds the layers of one drawing (not yet attached): [[overlay, layer], ...].
static NSArray<NSArray *> *inkBuild(NSDictionary *spec, BOOL animate, NSString **error) {
  NSString *shape = [spec[@"shape"] isKindOfClass:[NSString class]] ? [spec[@"shape"] lowercaseString] : @"";
  InkRGBA color = kInkDefault;
  if (spec[@"color"] && spec[@"color"] != [NSNull null] && !inkParseColor(spec[@"color"], &color)) {
    *error = @"Unknown color. Use a name (red, blue, ...) or #RRGGBB / #RRGGBBAA.";
    return nil;
  }
  NSMutableArray<NSArray *> *built = [NSMutableArray array];
  if ([shape isEqualToString:@"label"]) {
    double x = 0, y = 0;
    if (!inkNumber(spec, @"x", &x) || !inkNumber(spec, @"y", &y)) { *error = @"label needs x and y."; return nil; }
    NSString *text = [spec[@"text"] isKindOfClass:[NSString class]]
      ? [spec[@"text"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
    if (!text.length) { *error = @"label needs text."; return nil; }
    if (text.length > 300) text = [[text substringToIndex:299] stringByAppendingString:@"…"];
    double size = 15;
    inkNumber(spec, @"size", &size);
    size = fmax(9, fmin(48, size));
    BOOL plain = [spec[@"plain"] isKindOfClass:[NSNumber class]] && [spec[@"plain"] boolValue];
    NSFont *font = [NSFont systemFontOfSize:size weight:[spec[@"weight"] isEqual:@"regular"] ? NSFontWeightRegular : NSFontWeightSemibold];
    InkRGBA textColor = color;
    double wrap = 460;
    inkNumber(spec, @"maxWidth", &wrap);
    wrap = fmax(60, fmin(900, wrap));
    if (!plain) {
      double number = 0;
      inkNumber(spec, @"number", &number);
      double wrapWords = 320;
      inkNumber(spec, @"maxWidth", &wrapWords);
      for (GlideOverlay *overlay in gOverlays.allValues) {
        NSView *note = inkNote(text, size, fmax(60, fmin(900, wrapWords)), (NSInteger)number, color);
        CGRect global = CGRectMake(x, y, note.frame.size.width, note.frame.size.height);
        if (!CGRectIntersectsRect(global, overlay.bounds)) continue;
        CGPoint corner = inkLocal(overlay, x, y);
        note.frameOrigin = NSMakePoint(corner.x, corner.y - note.frame.size.height);
        [built addObject:@[ overlay, note ]];
      }
      return built;
    }
    NSAttributedString *rich = inkSymbolText(text, font, [NSColor colorWithSRGBRed:textColor.r green:textColor.g blue:textColor.b alpha:textColor.a]);
    CGSize textSize = inkMeasure(text, font, wrap);
    if (rich) {
      NSRect measured = [rich boundingRectWithSize:NSMakeSize(wrap, 4000) options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading];
      textSize = CGSizeMake(ceil(measured.size.width) + 2, ceil(measured.size.height));
    }
    double width = textSize.width, height = textSize.height;
    CGRect global = CGRectMake(x, y, width, height);
    for (GlideOverlay *overlay in gOverlays.allValues) {
      if (!CGRectIntersectsRect(global, overlay.bounds)) continue;
      CGPoint corner = inkLocal(overlay, x, y);
      CALayer *platter = [CALayer layer];
      platter.frame = CGRectMake(corner.x, corner.y - height, width, height);
      platter.shadowColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0, 0, 0, 1 }, 1);
      platter.shadowOpacity = 0.3;
      platter.shadowRadius = 4;
      platter.shadowOffset = CGSizeMake(0, -1);
      platter.contentsScale = overlay.scale;
      CGRect inner = CGRectMake(0, 0, textSize.width, textSize.height);
      [platter addSublayer:rich ? inkRichLayer(rich, inner, overlay.scale) : inkTextLayer(text, font, textColor, inner, overlay.scale)];
      if (animate) inkAnimateIn(platter, NO);
      [built addObject:@[ overlay, platter ]];
    }
    return built;
  }
  if ([shape isEqualToString:@"mark"]) {
    double x1 = 0, y1 = 0, x2 = 0, y2 = 0;
    if (!inkNumber(spec, @"x1", &x1) || !inkNumber(spec, @"y1", &y1) || !inkNumber(spec, @"x2", &x2) || !inkNumber(spec, @"y2", &y2)) { *error = @"mark needs x1, y1, x2 and y2."; return nil; }
    CGRect area = CGRectStandardize(CGRectMake(x1, y1, x2 - x1, y2 - y1));
    for (GlideOverlay *overlay in gOverlays.allValues) {
      if (!CGRectIntersectsRect(area, overlay.bounds)) continue;
      CGPoint corner = inkLocal(overlay, area.origin.x, area.origin.y);
      CALayer *mark = [CALayer layer];
      mark.frame = CGRectMake(corner.x, corner.y - area.size.height, area.size.width, area.size.height);
      double radius = fmin(fmax(5, fmin(area.size.width, area.size.height) * 0.28), 12);
      // From outside in: a dark line, the colour, a dark line. It stands out on any page.
      for (int ring = 0; ring < 3; ring += 1) {
        CALayer *line = [CALayer layer];
        double out = ring == 0 ? 1 : ring == 1 ? 0 : -2.5;
        line.frame = CGRectInset(mark.bounds, -out, -out);
        line.cornerRadius = fmax(1, radius + out);
        line.cornerCurve = kCACornerCurveContinuous;
        line.borderWidth = ring == 1 ? 2.5 : 1;
        line.borderColor = (__bridge CGColorRef)(ring == 1 ? inkCG(color, 1) : inkCG((InkRGBA){ 0, 0, 0, 1 }, ring == 0 ? 0.45 : 0.16));
        line.contentsScale = overlay.scale;
        [mark addSublayer:line];
      }
      CALayer *glow = [CALayer layer];
      glow.frame = mark.bounds;
      CGPathRef edge = CGPathCreateWithRoundedRect(glow.bounds, fmin(radius, area.size.width / 2 - 0.01), fmin(radius, area.size.height / 2 - 0.01), NULL);
      CGPathRef band = CGPathCreateCopyByStrokingPath(edge, NULL, 4, kCGLineCapRound, kCGLineJoinRound, 4);
      glow.shadowPath = band;
      CGPathRelease(edge);
      CGPathRelease(band);
      glow.shadowColor = (__bridge CGColorRef)inkCG(color, 1);
      glow.shadowOpacity = 0.55;
      glow.shadowRadius = 7;
      glow.shadowOffset = CGSizeZero;
      [mark insertSublayer:glow atIndex:0];
      if (animate) {
        inkAnimateIn(mark, NO);
        if (!inkCalm()) {
          double grow = 1 + 26 / fmax(26, fmax(area.size.width, area.size.height));
          [mark addAnimation:inkSpring(@"transform.scale", @(grow), @1) forKey:@"grow"];
          // One soft ring runs outwards, so the eye finds the place.
          CALayer *ping = [CALayer layer];
          ping.frame = mark.bounds;
          ping.cornerRadius = radius;
          ping.cornerCurve = kCACornerCurveContinuous;
          ping.borderWidth = 2;
          ping.borderColor = (__bridge CGColorRef)inkCG(color, 1);
          ping.opacity = 0;
          CABasicAnimation *wide = [CABasicAnimation animationWithKeyPath:@"bounds"], *round = [CABasicAnimation animationWithKeyPath:@"cornerRadius"], *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
          wide.fromValue = [NSValue valueWithRect:NSRectFromCGRect(ping.bounds)];
          wide.toValue = [NSValue valueWithRect:NSRectFromCGRect(CGRectInset(ping.bounds, -16, -16))];
          round.fromValue = @(radius);
          round.toValue = @(radius + 16);
          fade.fromValue = @0.8;
          fade.toValue = @0;
          CAAnimationGroup *beat = [CAAnimationGroup animation];
          beat.animations = @[ wide, round, fade ];
          beat.duration = 0.75;
          beat.repeatCount = 2;
          beat.beginTime = CACurrentMediaTime() + 0.12;
          beat.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
          [ping addAnimation:beat forKey:@"ping"];
          [mark addSublayer:ping];
        }
      }
      [built addObject:@[ overlay, mark ]];
    }
    return built;
  }
  if ([shape isEqualToString:@"platter"]) {
    double x1 = 0, y1 = 0, x2 = 0, y2 = 0, radius = 14;
    if (!inkNumber(spec, @"x1", &x1) || !inkNumber(spec, @"y1", &y1) || !inkNumber(spec, @"x2", &x2) || !inkNumber(spec, @"y2", &y2)) { *error = @"platter needs x1, y1, x2 and y2."; return nil; }
    inkNumber(spec, @"radius", &radius);
    CGRect area = CGRectStandardize(CGRectMake(x1, y1, x2 - x1, y2 - y1));
    InkRGBA tint = { 0.07, 0.07, 0.09, 1 };
    BOOL tinted = inkParseColor(spec[@"tint"], &tint);
    for (GlideOverlay *overlay in gOverlays.allValues) {
      if (!CGRectIntersectsRect(area, overlay.bounds)) continue;
      CGPoint corner = inkLocal(overlay, area.origin.x, area.origin.y);
      CALayer *card = [CALayer layer];
      card.frame = CGRectMake(corner.x, corner.y - area.size.height, area.size.width, area.size.height);
      card.backgroundColor = (__bridge CGColorRef)inkCG(tint, tinted ? 0.78 : 0.86);
      card.cornerRadius = fmax(0, fmin(radius, fmin(area.size.width, area.size.height) / 2));
      card.borderColor = (__bridge CGColorRef)inkCG((InkRGBA){ 1, 1, 1, 1 }, 0.16);
      card.borderWidth = 1;
      card.shadowColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0, 0, 0, 1 }, 1);
      card.shadowOpacity = 0.35;
      card.shadowRadius = 14;
      card.shadowOffset = CGSizeMake(0, -6);
      if (animate) inkAnimateIn(card, NO);
      [built addObject:@[ overlay, card ]];
    }
    return built;
  }
  double width = 4;
  inkNumber(spec, @"width", &width);
  width = fmax(1, fmin(24, width));
  double pad = width + 4;
  BOOL closed = NO;
  CGMutablePathRef path = CGPathCreateMutable();
  if ([shape isEqualToString:@"line"] || [shape isEqualToString:@"arrow"]) {
    double x1 = 0, y1 = 0, x2 = 0, y2 = 0;
    if (!inkNumber(spec, @"x1", &x1) || !inkNumber(spec, @"y1", &y1) || !inkNumber(spec, @"x2", &x2) || !inkNumber(spec, @"y2", &y2)) {
      CGPathRelease(path);
      *error = [NSString stringWithFormat:@"%@ needs x1, y1, x2 and y2.", shape];
      return nil;
    }
    CGPathMoveToPoint(path, NULL, x1, y1);
    CGPathAddLineToPoint(path, NULL, x2, y2);
    if ([shape isEqualToString:@"arrow"] && hypot(x2 - x1, y2 - y1) > 0.5) {
      double angle = atan2(y2 - y1, x2 - x1), head = fmax(12, width * 3.2), spread = 0.5;
      CGPathMoveToPoint(path, NULL, x2 - head * cos(angle - spread), y2 - head * sin(angle - spread));
      CGPathAddLineToPoint(path, NULL, x2, y2);
      CGPathAddLineToPoint(path, NULL, x2 - head * cos(angle + spread), y2 - head * sin(angle + spread));
      pad += 2;
    }
  } else if ([shape isEqualToString:@"circle"]) {
    double cx = 0, cy = 0, r = 0;
    if (!inkNumber(spec, @"cx", &cx) || !inkNumber(spec, @"cy", &cy) || !inkNumber(spec, @"r", &r) || r <= 0 || r > 20000) {
      CGPathRelease(path);
      *error = @"circle needs cx, cy and a radius r > 0.";
      return nil;
    }
    CGPathAddEllipseInRect(path, NULL, CGRectMake(cx - r, cy - r, 2 * r, 2 * r));
    closed = YES;
  } else if ([shape isEqualToString:@"arc"]) {
    double cx = 0, cy = 0, r = 0, from = 0, to = 0;
    if (!inkNumber(spec, @"cx", &cx) || !inkNumber(spec, @"cy", &cy) || !inkNumber(spec, @"r", &r) || !inkNumber(spec, @"start", &from) || !inkNumber(spec, @"end", &to) || r <= 0 || r > 20000) {
      CGPathRelease(path);
      *error = @"arc needs cx, cy, r, start and end.";
      return nil;
    }
    // Degrees, clockwise as seen on screen, 0 pointing right.
    double sweep = fmax(-360, fmin(360, to - from));
    CGPathAddRelativeArc(path, NULL, cx, cy, r, from * M_PI / 180, sweep * M_PI / 180);
  } else if ([shape isEqualToString:@"rect"]) {
    double x1 = 0, y1 = 0, x2 = 0, y2 = 0;
    if (!inkNumber(spec, @"x1", &x1) || !inkNumber(spec, @"y1", &y1) || !inkNumber(spec, @"x2", &x2) || !inkNumber(spec, @"y2", &y2)) {
      CGPathRelease(path);
      *error = @"rect needs x1, y1, x2 and y2.";
      return nil;
    }
    CGRect rect = CGRectStandardize(CGRectMake(x1, y1, x2 - x1, y2 - y1));
    double radius = fmin(6, fmin(rect.size.width, rect.size.height) / 2 - 0.01);
    if (radius > 0.5) CGPathAddRoundedRect(path, NULL, rect, radius, radius);
    else CGPathAddRect(path, NULL, rect);
    closed = YES;
  } else if ([shape isEqualToString:@"polyline"]) {
    NSArray *points = [spec[@"points"] isKindOfClass:[NSArray class]] ? spec[@"points"] : nil;
    if (points.count < 2 || points.count > 500) {
      CGPathRelease(path);
      *error = @"polyline needs 2 to 500 points as [[x,y],...].";
      return nil;
    }
    BOOL smooth = points.count > 2 && [spec[@"smooth"] isKindOfClass:[NSNumber class]] && [spec[@"smooth"] boolValue];
    CGPoint all[500];
    for (NSUInteger index = 0; index < points.count; index += 1) {
      CGPoint point;
      if (!inkPoint(points[index], &point)) {
        CGPathRelease(path);
        *error = [NSString stringWithFormat:@"polyline point %lu is not [x,y].", (unsigned long)index];
        return nil;
      }
      all[index] = point;
      if (index == 0) CGPathMoveToPoint(path, NULL, point.x, point.y); else if (!smooth) CGPathAddLineToPoint(path, NULL, point.x, point.y);
    }
    // A pen line passes through every point without corners.
    for (NSUInteger index = 0; smooth && index + 1 < points.count; index += 1) {
      CGPoint before = all[index ? index - 1 : 0], a = all[index], b = all[index + 1], after = all[index + 2 < points.count ? index + 2 : index + 1];
      CGPathAddCurveToPoint(path, NULL, a.x + (b.x - before.x) / 6, a.y + (b.y - before.y) / 6, b.x - (after.x - a.x) / 6, b.y - (after.y - a.y) / 6, b.x, b.y);
    }
  } else {
    CGPathRelease(path);
    *error = @"Unknown shape. Use label, line, arrow, circle, arc, rect, polyline or platter.";
    return nil;
  }
  id fill = closed ? spec[@"fill"] : nil;
  InkRGBA fillColor = color;
  BOOL filled = NO;
  if ([fill isKindOfClass:[NSNumber class]] && [fill boolValue]) { filled = YES; fillColor.a = color.a * 0.22; }
  else if (inkParseColor(fill, &fillColor)) filled = YES;
  CGRect box = CGRectInset(CGPathGetPathBoundingBox(path), -pad, -pad);
  for (GlideOverlay *overlay in gOverlays.allValues) {
    if (!CGRectIntersectsRect(box, overlay.bounds)) continue;
    // Global (y down) -> this window's layer space (y up).
    CGAffineTransform toLocal = CGAffineTransformMake(1, 0, 0, -1, -overlay.bounds.origin.x, overlay.bounds.size.height + overlay.bounds.origin.y);
    CGPathRef local = CGPathCreateCopyByTransformingPath(path, &toLocal);
    CGRect frame = CGRectInset(CGPathGetPathBoundingBox(local), -pad, -pad);
    CGAffineTransform shift = CGAffineTransformMakeTranslation(-frame.origin.x, -frame.origin.y);
    CGPathRef moved = CGPathCreateCopyByTransformingPath(local, &shift);
    CGPathRelease(local);
    CAShapeLayer *layer = [CAShapeLayer layer];
    layer.frame = frame;
    layer.path = moved;
    CGPathRelease(moved);
    layer.strokeColor = (__bridge CGColorRef)inkCG(color, 1);
    layer.fillColor = filled ? (__bridge CGColorRef)inkCG(fillColor, 1) : NULL;
    layer.lineWidth = width;
    layer.lineCap = kCALineCapRound;
    layer.lineJoin = kCALineJoinRound;
    layer.contentsScale = overlay.scale;
    CAShapeLayer *rim = [CAShapeLayer layer];
    rim.frame = layer.frame;
    rim.path = layer.path;
    rim.strokeColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0, 0, 0, 1 }, 0.5);
    rim.fillColor = NULL;
    rim.lineWidth = width + 2;
    rim.lineCap = kCALineCapRound;
    rim.lineJoin = kCALineJoinRound;
    rim.shadowColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0, 0, 0, 1 }, 1);
    rim.shadowOpacity = 0.3;
    rim.shadowRadius = 3;
    rim.shadowOffset = CGSizeMake(0, -1);
    rim.contentsScale = overlay.scale;
    double drawMs = 0;
    BOOL written = animate && inkNumber(spec, @"drawMs", &drawMs) && drawMs > 0;
    for (CAShapeLayer *each in @[ rim, layer ]) {
      if (animate) inkAnimateIn(each, YES);
      if (written) {
        CABasicAnimation *write = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
        write.fromValue = @0;
        write.toValue = @1;
        write.duration = fmin(4, drawMs / 1000);
        write.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [each addAnimation:write forKey:@"draw"];
      }
      [built addObject:@[ overlay, each ]];
    }
  }
  CGPathRelease(path);
  return built;
}

static void inkAttach(NSString *drawId, NSArray<NSArray *> *built, BOOL animate) {
  NSMutableArray *parts = [NSMutableArray array];
  for (NSArray *pair in built) {
    GlideOverlay *overlay = pair[0];
    id part = pair[1];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if ([part isKindOfClass:[NSView class]]) {
      NSView *note = part;
      [overlay.notes addSubview:note];
      if (animate) {
        // It grows out of its corner next to the pointer.
        CALayer *layer = note.layer;
        inkAnimateIn(layer, NO);
        if (!inkCalm()) {
          CATransform3D small = CATransform3DMakeTranslation(-note.frame.size.width * 0.07, note.frame.size.height * 0.07 + 5, 0);
          small = CATransform3DScale(small, 0.86, 0.86, 1);
          [layer addAnimation:inkSpring(@"transform", [NSValue valueWithCATransform3D:small], [NSValue valueWithCATransform3D:CATransform3DIdentity]) forKey:@"grow"];
        }
      }
    } else [overlay.ink addSublayer:part];
    [CATransaction commit];
    [parts addObject:part];
  }
  gInkLayers[drawId] = parts;
}

// Redraws every stored drawing (after the displays changed).
static void inkRebuildAll(void) {
  for (NSString *drawId in [gInkOrder copy]) {
    inkDetach(gInkLayers[drawId], NO);
    NSString *error = nil;
    NSArray *built = inkBuild(gInkSpecs[drawId], NO, &error);
    inkAttach(drawId, built ?: @[], NO);
  }
}

static void inkRemoveReviewLayers(void) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (GlideOverlay *overlay in gOverlays.allValues) {
    inkDetach(overlay.review, YES);
    overlay.review = nil;
  }
  gAllowRect = gDenyRect = gCardRect = CGRectZero;
  [CATransaction commit];
}

// One overlay per active display (mirrors share one). Main thread.
static void inkSyncOverlays(void) {
  if (!gOverlays) {
    gOverlays = [NSMutableDictionary dictionary];
    gInkSpecs = [NSMutableDictionary dictionary];
    gInkOrder = [NSMutableArray array];
    gInkLayers = [NSMutableDictionary dictionary];
  }
  uint32_t count = 0;
  CGDirectDisplayID ids[16];
  if (CGGetActiveDisplayList(16, ids, &count) != kCGErrorSuccess) count = 0;
  double primaryHeight = CGDisplayBounds(CGMainDisplayID()).size.height;
  NSMutableSet<NSNumber *> *seen = [NSMutableSet set];
  for (uint32_t index = 0; index < count; index += 1) {
    if (CGDisplayMirrorsDisplay(ids[index]) != kCGNullDirectDisplay) continue;
    CGRect bounds = CGDisplayBounds(ids[index]);
    if (CGRectIsEmpty(bounds)) continue;
    GlideOverlay *overlay = gOverlays[@(ids[index])];
    if (!overlay) {
      overlay = inkMakeOverlay(ids[index]);
      gOverlays[@(ids[index])] = overlay;
    }
    inkPlaceOverlay(overlay, bounds, primaryHeight);
    [seen addObject:@(ids[index])];
  }
  for (NSNumber *key in gOverlays.allKeys) {
    if ([seen containsObject:key]) continue;
    [gOverlays[key].window orderOut:nil];
    [gOverlays removeObjectForKey:key];
  }
  gCursorShown = NO;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (GlideOverlay *overlay in gOverlays.allValues) overlay.cursor.opacity = 0;
  [CATransaction commit];
  inkRebuildAll();
}

static void inkEnsureOverlays(void) {
  if (!gOverlays.count) inkSyncOverlays();
}

static NSString *inkIdString(id value) {
  if ([value isKindOfClass:[NSString class]] && [value length]) return [value length] > 128 ? [value substringToIndex:128] : value;
  if ([value isKindOfClass:[NSNumber class]]) return [value stringValue];
  return nil;
}

static NSDictionary *inkDraw(NSDictionary *spec, NSString **error) {
  inkEnsureOverlays();
  NSString *drawId = inkIdString(spec[@"id"]) ?: [NSString stringWithFormat:@"ink-%lu", ++gInkAuto];
  NSArray *built = inkBuild(spec, gInkSpecs[inkIdString(spec[@"id"]) ?: @""] == nil, error);
  if (!built) return nil;
  BOOL again = gInkSpecs[drawId] != nil;
  inkForget(drawId, NO);
  NSMutableDictionary *stored = [spec mutableCopy];
  stored[@"id"] = drawId;
  [stored removeObjectForKey:@"rid"];
  gInkSpecs[drawId] = stored;
  [gInkOrder addObject:drawId];
  inkAttach(drawId, built, !again);
  while (gInkOrder.count > kInkMaxDrawings) inkForget(gInkOrder.firstObject, YES);
  return @{ @"drawId": drawId, @"visible": @((BOOL)(built.count > 0)), @"drawings": @(gInkOrder.count) };
}

static NSDictionary *inkErase(id value) {
  NSString *drawId = inkIdString(value);
  NSUInteger erased = 0;
  if (drawId) {
    erased = gInkSpecs[drawId] ? 1 : 0;
    inkForget(drawId, YES);
  } else {
    erased = gInkOrder.count;
    for (NSString *each in [gInkOrder copy]) inkForget(each, YES);
  }
  return @{ @"erased": @(erased), @"drawings": @(gInkOrder.count) };
}

static void inkCursorHide(double seconds) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (GlideOverlay *overlay in gOverlays.allValues) {
    CAShapeLayer *cursor = overlay.cursor;
    if (cursor.opacity <= 0) continue;
    CALayer *presentation = cursor.presentationLayer;
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(presentation ? presentation.opacity : cursor.opacity);
    fade.toValue = @0;
    fade.duration = seconds;
    cursor.opacity = 0;
    [cursor addAnimation:fade forKey:@"fade"];
  }
  [CATransaction commit];
  gCursorShown = NO;
}

static void inkCursorHideForUser(void) {
  if (gCursorShown) inkCursorHide(0.12);
}

static void inkCursorArmFade(void) {
  if (gCursorTimer) return;
  gCursorTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
  dispatch_source_set_timer(gCursorTimer, dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), 200 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
  dispatch_source_set_event_handler(gCursorTimer, ^{
    if (gCursorShown && (gInkOrder.count > 0 || liveNow() - atomic_load(&gLastAgentActionAt) < kCursorFadeAfter)) return; // it stays with its marks
    if (gCursorShown) inkCursorHide(0.35);
    if (gCursorTimer) { dispatch_source_cancel(gCursorTimer); gCursorTimer = nil; }
  });
  dispatch_resume(gCursorTimer);
}

static void inkCursorApply(CGPoint point, BOOL press) {
  if (!atomic_load(&gCursorEnabled)) return;
  inkEnsureOverlays();
  GlideOverlay *target = inkOverlayAt(point);
  if (!target) return;
  CAShapeLayer *cursor = target.cursor;
  CGPoint local = inkLocal(target, point.x, point.y);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (GlideOverlay *overlay in gOverlays.allValues) {
    if (overlay == target || overlay.cursor.opacity <= 0) continue;
    [overlay.cursor removeAllAnimations];
    overlay.cursor.opacity = 0;
  }
  BOOL shown = gCursorShown && gCursorDisplay == target.displayID && cursor.opacity > 0;
  if (!shown) {
    [cursor removeAllAnimations];
    cursor.position = local;
    cursor.opacity = 1;
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @0;
    fade.toValue = @1;
    fade.duration = 0.12;
    [cursor addAnimation:fade forKey:@"fade"];
  } else {
    CALayer *presentation = cursor.presentationLayer;
    CGPoint from = presentation ? presentation.position : cursor.position;
    cursor.position = local;
    // Eases toward each new point; cheap trailing motion, no physics.
    CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position"];
    move.fromValue = [NSValue valueWithPoint:NSPointFromCGPoint(from)];
    move.toValue = [NSValue valueWithPoint:NSPointFromCGPoint(local)];
    move.duration = 0.06;
    move.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [cursor addAnimation:move forKey:@"move"];
  }
  if (press) {
    CAKeyframeAnimation *squeeze = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    squeeze.values = @[ @1, @0.8, @1 ];
    squeeze.duration = 0.18;
    [cursor addAnimation:squeeze forKey:@"press"];
  }
  [CATransaction commit];
  gCursorShown = YES;
  gCursorDisplay = target.displayID;
  inkCursorArmFade();
}

// Any thread (the input queue): coalesces pointer updates into at most one
// pending main-thread hop.
static void inkCursorTouch(CGPoint point, BOOL press) {
  atomic_store(&gLastAgentActionAt, liveNow());
  BOOL told = atomic_load(&gCursorTold);
  if (!told && !atomic_load(&gCursorEnabled)) return;
  atomic_store(&gCursorX, point.x);
  atomic_store(&gCursorY, point.y);
  if (press) {
    if (told) liveEmit(@{ @"ev": @"cursor", @"x": @(point.x), @"y": @(point.y), @"press": @YES });
    else dispatch_async(dispatch_get_main_queue(), ^{ inkCursorApply(point, YES); });
    return;
  }
  if (atomic_exchange(&gCursorMovePending, true)) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    atomic_store(&gCursorMovePending, false);
    CGPoint now = CGPointMake(atomic_load(&gCursorX), atomic_load(&gCursorY));
    if (told) liveEmit(@{ @"ev": @"cursor", @"x": @(round(now.x * 10) / 10), @"y": @(round(now.y * 10) / 10) });
    else inkCursorApply(now, NO);
  });
}

// Only the drawn pointer goes there; the real mouse stays where it is.
static void inkCursorFly(CGPoint to, double ms) {
  atomic_store(&gLastAgentActionAt, liveNow());
  if (atomic_load(&gCursorTold)) { liveEmit(@{ @"ev": @"cursor", @"x": @(to.x), @"y": @(to.y), @"fly": @(ms) }); return; }
  if (!atomic_load(&gCursorEnabled)) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    inkEnsureOverlays();
    GlideOverlay *target = inkOverlayAt(to);
    if (!target) return;
    if (!gCursorShown || gCursorDisplay != target.displayID) inkCursorApply(CGRectContainsPoint(target.bounds, liveCursor()) ? liveCursor() : to, NO);
    CAShapeLayer *cursor = target.cursor;
    CALayer *presentation = cursor.presentationLayer;
    CGPoint from = presentation ? presentation.position : cursor.position, end = inkLocal(target, to.x, to.y);
    // A slight arc, slow at both ends, the way a hand goes.
    double distance = hypot(end.x - from.x, end.y - from.y), bend = fmin(46, distance * 0.12);
    CGPoint middle = CGPointMake((from.x + end.x) / 2 - (end.y - from.y) / fmax(1, distance) * bend, (from.y + end.y) / 2 + (end.x - from.x) / fmax(1, distance) * bend);
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, from.x, from.y);
    CGPathAddQuadCurveToPoint(path, NULL, middle.x, middle.y, end.x, end.y);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    cursor.position = end;
    CAKeyframeAnimation *fly = [CAKeyframeAnimation animationWithKeyPath:@"position"];
    fly.path = path;
    fly.duration = fmax(0.05, ms / 1000);
    fly.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.45 :0 :0.15 :1];
    fly.calculationMode = kCAAnimationPaced;
    [cursor addAnimation:fly forKey:@"move"];
    [CATransaction commit];
    CGPathRelease(path);
    inkCursorArmFade();
  });
}

static CAShapeLayer *inkCircle(CGPoint center, double radius, double width, id stroke, id fill, double scale) {
  CAShapeLayer *layer = [CAShapeLayer layer];
  double box = 2 * radius + 8;
  layer.bounds = CGRectMake(0, 0, box, box);
  layer.position = center;
  CGPathRef circle = CGPathCreateWithEllipseInRect(CGRectMake(4, 4, 2 * radius, 2 * radius), NULL);
  layer.path = circle;
  CGPathRelease(circle);
  layer.strokeColor = (__bridge CGColorRef)stroke;
  layer.fillColor = (__bridge CGColorRef)fill;
  layer.lineWidth = width;
  layer.contentsScale = scale;
  return layer;
}

// A button of the card, with the key that does the same: white for yes, only a shade for no.
static NSView *inkChoice(NSString *name, NSString *key, BOOL yes) {
  const double height = 28, pad = 12, cap = 18;
  NSColor *ink = yes ? [NSColor colorWithWhite:0.07 alpha:1] : NSColor.whiteColor;
  NSTextField *words = inkWords(name, [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], ink, 240), *sign = inkWords(key, [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium], [ink colorWithAlphaComponent:0.72], 60);
  double keyW = sign.frame.size.width + 10;
  NSView *button = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, pad + words.frame.size.width + 8 + keyW + 6, height)], *back = [[NSView alloc] initWithFrame:NSMakeRect(pad + words.frame.size.width + 8, (height - cap) / 2, keyW, cap)];
  button.wantsLayer = back.wantsLayer = YES;
  button.layer.cornerRadius = height / 2;
  button.layer.backgroundColor = [NSColor colorWithWhite:1 alpha:yes ? 0.94 : 0.16].CGColor;
  back.layer.cornerRadius = cap / 2;
  back.layer.backgroundColor = [ink colorWithAlphaComponent:0.12].CGColor;
  words.frameOrigin = NSMakePoint(pad, (height - words.frame.size.height) / 2);
  sign.frameOrigin = NSMakePoint((keyW - sign.frame.size.width) / 2, (cap - sign.frame.size.height) / 2);
  [back addSubview:sign];
  [button addSubview:words];
  [button addSubview:back];
  return button;
}

// The card that says what comes next, beside the place where it happens. A line that runs out
// means that it goes by itself; without one it waits for a yes.
static void inkShowReview(CGPoint point, double ms, NSDictionary *card, BOOL approve, unsigned long long token) {
  dispatch_async(dispatch_get_main_queue(), ^{
    inkEnsureOverlays();
    inkRemoveReviewLayers();
    gReviewShown = token;
    GlideOverlay *overlay = inkOverlayAt(point);
    if (!overlay) return;
    BOOL aim = [card[@"aim"] boolValue];
    CGRect bounds = overlay.bounds;
    NSMutableArray *shown = [NSMutableArray array];
    if (aim) {
      InkRGBA accent = gCursorColor;
      CGPoint center = inkLocal(overlay, point.x, point.y);
      id dark = inkCG((InkRGBA){ 0, 0, 0, 1 }, 0.45), color = inkCG(accent, 1);
      CAShapeLayer *pulse = inkCircle(center, 15, 2, color, nil, overlay.scale), *rim = inkCircle(center, 15, 5, dark, nil, overlay.scale), *ring = inkCircle(center, 15, 3, color, inkCG(accent, 0.16), overlay.scale);
      pulse.opacity = 0;
      CABasicAnimation *grow = [CABasicAnimation animationWithKeyPath:@"transform.scale"], *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
      grow.fromValue = @1;
      grow.toValue = @2;
      fade.fromValue = @0.9;
      fade.toValue = @0;
      CAAnimationGroup *beat = [CAAnimationGroup animation];
      beat.animations = @[ grow, fade ];
      beat.duration = 1.2;
      beat.repeatCount = HUGE_VALF;
      beat.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
      [pulse addAnimation:beat forKey:@"pulse"];
      [shown addObjectsFromArray:@[ pulse, rim, ring ]];
    }

    // From the top: a name too long for a button, why it is asked, the exact thing, the two buttons.
    const double pad = 10, wrap = 320, between = 6;
    NSString *name = card[@"label"], *note = card[@"note"], *text = card[@"text"];
    NSFont *bold = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], *mono = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    BOOL longName = [name sizeWithAttributes:@{ NSFontAttributeName: bold }].width > 210;
    NSMutableArray<NSTextField *> *lines = [NSMutableArray array];
    if (longName) [lines addObject:inkWords(name, bold, NSColor.whiteColor, wrap)];
    if (note.length) [lines addObject:inkWords(note, [NSFont systemFontOfSize:12.5], [NSColor colorWithWhite:1 alpha:0.78], wrap)];
    if (text.length) [lines addObject:inkWords(text, mono, NSColor.whiteColor, wrap)];
    NSArray<NSView *> *buttons = @[ inkChoice(longName ? @"Yes" : name, @"tab \u21E5", YES), inkChoice(@"Don\u2019t", @"esc", NO) ];
    double width = buttons[0].frame.size.width + between + buttons[1].frame.size.width, height = pad + buttons[0].frame.size.height + (approve ? pad : 13);
    for (NSTextField *line in lines) { width = fmax(width, line.frame.size.width + 8); height += line.frame.size.height + 7; }
    width += 2 * pad;
    double gx = point.x + 24, gy = point.y + 22;
    if (gx + width > CGRectGetMaxX(bounds) - 8) gx = point.x - 24 - width;
    if (gy + height > CGRectGetMaxY(bounds) - 8) gy = point.y - 22 - height;
    gx = fmax(bounds.origin.x + 8, fmin(CGRectGetMaxX(bounds) - 8 - width, gx));
    gy = fmax(bounds.origin.y + 8, fmin(CGRectGetMaxY(bounds) - 8 - height, gy));
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    content.wantsLayer = YES;
    double top = height - pad;
    for (NSTextField *line in lines) {
      top -= line.frame.size.height;
      line.frameOrigin = NSMakePoint(pad + 4, top);
      [content addSubview:line];
      top -= 7;
    }
    double left = pad;
    for (NSView *button in buttons) {
      NSSize size = button.frame.size;
      button.frameOrigin = NSMakePoint(left, top - size.height);
      [content addSubview:button];
      CGRect place = CGRectMake(gx + left, gy + height - top, size.width, size.height);
      if (button == buttons[0]) gAllowRect = place; else gDenyRect = place;
      left += size.width + between;
    }
    gCardRect = CGRectMake(gx, gy, width, height);
    if (approve) {
      // Off the control while the user decides: a click where the pointer
      // happens to be must not do the very thing they are asked about. It waits
      // on the card's corner, where a click decides nothing.
      CGPoint pointer = liveCursor();
      if (aim && hypot(pointer.x - point.x, pointer.y - point.y) < 40) postMoveTo(CGPointMake(gx + width - 5, gy + 5), pointer);
    } else {
      CALayer *line = [CALayer layer], *rest = [CALayer layer];
      line.frame = CGRectMake(pad + 6, 6, width - 2 * pad - 12, 2);
      line.cornerRadius = rest.cornerRadius = 1;
      line.backgroundColor = [NSColor colorWithWhite:1 alpha:0.18].CGColor;
      rest.anchorPoint = CGPointMake(0, 0.5);
      rest.bounds = CGRectMake(0, 0, line.bounds.size.width, 2);
      rest.position = CGPointMake(0, 1);
      rest.backgroundColor = NSColor.whiteColor.CGColor;
      CABasicAnimation *countdown = [CABasicAnimation animationWithKeyPath:@"transform.scale.x"];
      countdown.fromValue = @1;
      countdown.toValue = @0.001;
      countdown.duration = ms / 1000.0;
      countdown.fillMode = kCAFillModeForwards;
      countdown.removedOnCompletion = NO;
      [rest addAnimation:countdown forKey:@"countdown"];
      [line addSublayer:rest];
      [content.layer addSublayer:line];
    }

    NSView *glass = inkGlass(content, 20, YES);
    CGPoint corner = inkLocal(overlay, gx, gy);
    glass.frameOrigin = NSMakePoint(corner.x, corner.y - height);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (CALayer *each in shown) [overlay.root addSublayer:each];
    [overlay.notes addSubview:glass];
    [CATransaction commit];
    for (CALayer *each in shown) if (each != shown[0]) inkAnimateIn(each, NO);
    inkAnimateIn(glass.layer, NO);
    overlay.review = [shown arrayByAddingObject:glass];
  });
}

static void inkClearReview(unsigned long long token) {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (gReviewShown != token) return;
    inkRemoveReviewLayers();
    gReviewShown = 0;
  });
}

static NSDictionary *inkState(void) {
  NSMutableArray *list = [NSMutableArray array];
  for (GlideOverlay *overlay in gOverlays.allValues) {
    NSMutableDictionary *entry = [@{
      @"displayId": @(overlay.displayID), @"bounds": rectJSON(overlay.bounds), @"scale": @(overlay.scale),
      @"windowNumber": @(overlay.window.windowNumber), @"inkLayers": @(overlay.ink.sublayers.count),
      @"review": @((BOOL)(overlay.review != nil)), @"cursorOpacity": @(overlay.cursor.opacity),
      @"sharingType": @(overlay.window.sharingType), @"visible": @(overlay.window.visible),
    } mutableCopy];
    CFArrayRef info = CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, (CGWindowID)overlay.window.windowNumber);
    if (info && CFArrayGetCount(info) > 0) {
      NSDictionary *window = (__bridge NSDictionary *)CFArrayGetValueAtIndex(info, 0);
      entry[@"serverSharingState"] = window[(__bridge NSString *)kCGWindowSharingState] ?: [NSNull null];
      entry[@"serverOnScreen"] = window[(__bridge NSString *)kCGWindowIsOnscreen] ?: @NO;
      entry[@"serverLayer"] = window[(__bridge NSString *)kCGWindowLayer] ?: [NSNull null];
    }
    if (info) CFRelease(info);
    [list addObject:entry];
  }
  return @{ @"overlays": list, @"drawings": @(gInkOrder.count), @"cursorEnabled": @(atomic_load(&gCursorEnabled)),
            @"cursorShown": @(gCursorShown), @"reviewShown": @((BOOL)(gReviewShown != 0)),
            @"reviewKeyTap": @((BOOL)(gReviewTap != NULL)), @"allow": rectJSON(gAllowRect), @"deny": rectJSON(gDenyRect), @"card": rectJSON(gCardRect) };
}

// ---------------------------------------------------------------- accessibility probe

static dispatch_queue_t gAXQueue;

static NSString *axText(CFTypeRef value) {
  if (!value) return nil;
  CFTypeID type = CFGetTypeID(value);
  if (type == CFStringGetTypeID()) return [(__bridge NSString *)value copy];
  if (type == CFAttributedStringGetTypeID()) return [(__bridge NSAttributedString *)value string];
  if (type == CFNumberGetTypeID()) return [(__bridge NSNumber *)value stringValue];
  if (type == CFBooleanGetTypeID()) return CFBooleanGetValue((CFBooleanRef)value) ? @"true" : @"false";
  if (type == CFURLGetTypeID()) return [(__bridge NSURL *)value absoluteString];
  return nil;
}

static NSString *axClip(NSString *text, NSUInteger limit) {
  if (text.length <= limit) return text;
  return [[text substringToIndex:limit - 1] stringByAppendingString:@"…"];
}

// One round trip for every attribute. nil when the element does not answer.
static NSMutableDictionary *axDescribe(AXUIElementRef element, BOOL *timedOut) {
  AXUIElementSetMessagingTimeout(element, 0.3f);
  NSArray *names = @[ (__bridge NSString *)kAXRoleAttribute, (__bridge NSString *)kAXSubroleAttribute,
                      (__bridge NSString *)kAXTitleAttribute, (__bridge NSString *)kAXDescriptionAttribute,
                      (__bridge NSString *)kAXValueAttribute, (__bridge NSString *)kAXHelpAttribute,
                      (__bridge NSString *)kAXPositionAttribute, (__bridge NSString *)kAXSizeAttribute,
                      (__bridge NSString *)kAXEnabledAttribute ];
  NSArray *keys = @[ @"role", @"subrole", @"title", @"description", @"value", @"help" ];
  CFArrayRef values = NULL;
  AXError error = AXUIElementCopyMultipleAttributeValues(element, (__bridge CFArrayRef)names, 0, &values);
  if (error != kAXErrorSuccess || !values) {
    if (error == kAXErrorCannotComplete && timedOut) *timedOut = YES;
    if (values) CFRelease(values);
    return nil;
  }
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  CFIndex count = CFArrayGetCount(values);
  CGPoint position = CGPointZero;
  CGSize size = CGSizeZero;
  BOOL hasPosition = NO, hasSize = NO;
  for (CFIndex index = 0; index < count && index < (CFIndex)names.count; index += 1) {
    CFTypeRef value = CFArrayGetValueAtIndex(values, index);
    if (!value) continue;
    if (CFGetTypeID(value) == AXValueGetTypeID()) {
      AXValueRef axValue = (AXValueRef)value;
      if (AXValueGetType(axValue) == kAXValueTypeCGPoint) hasPosition = AXValueGetValue(axValue, kAXValueTypeCGPoint, &position);
      else if (AXValueGetType(axValue) == kAXValueTypeCGSize) hasSize = AXValueGetValue(axValue, kAXValueTypeCGSize, &size);
      continue;
    }
    if (index == 8 && CFGetTypeID(value) == CFBooleanGetTypeID() && !CFBooleanGetValue(value)) info[@"disabled"] = @YES;
    if (index >= (CFIndex)keys.count) continue;
    NSString *text = axText(value);
    if (text.length) info[keys[index]] = axClip(text, 200);
  }
  CFRelease(values);
  if ([info[@"subrole"] isEqualToString:@"AXSecureTextField"]) [info removeObjectForKey:@"value"];
  if (hasPosition && hasSize) info[@"frame"] = rectJSON(CGRectMake(position.x, position.y, size.width, size.height));
  return info;
}

static BOOL axLabelled(NSDictionary *info) {
  return [info[@"title"] length] > 0 || [info[@"description"] length] > 0;
}

static void axProbe(id requestId, double x, double y) {
  if (!AXIsProcessTrusted()) {
    liveReply(requestId, NO, @"ax_unavailable", @"Accessibility is not allowed for the input helper.", nil);
    return;
  }
  double deadline = liveNow() + 0.6;
  AXUIElementRef system = AXUIElementCreateSystemWide();
  AXUIElementSetMessagingTimeout(system, 0.3f);
  AXUIElementRef hit = NULL;
  AXError error = AXUIElementCopyElementAtPosition(system, (float)x, (float)y, &hit);
  CFRelease(system);
  pid_t found = 0;
  if (hit && AXUIElementGetPid(hit, &found) == kAXErrorSuccess && [gOwnPids containsObject:@(found)]) { // Glide's own window lies there: what is behind it counts
    CFRelease(hit);
    hit = NULL;
    pid_t behind = pidUnder(CGPointMake(x, y));
    if (behind) {
      AXUIElementRef app = AXUIElementCreateApplication(behind);
      AXUIElementSetMessagingTimeout(app, 0.3f);
      error = AXUIElementCopyElementAtPosition(app, (float)x, (float)y, &hit);
      CFRelease(app);
    }
  }
  if (error != kAXErrorSuccess || !hit) {
    if (hit) CFRelease(hit);
    BOOL timeout = error == kAXErrorCannotComplete;
    liveReply(requestId, NO, timeout ? @"ax_timeout" : @"ax_none",
      timeout ? @"The app under that point did not answer in time." : [NSString stringWithFormat:@"No accessibility element there (AX error %d).", (int)error], nil);
    return;
  }
  pid_t owner = 0;
  if (gPrivateBundles.count && AXUIElementGetPid(hit, &owner) == kAXErrorSuccess && isPrivatePid(owner)) { CFRelease(hit); privateReply(requestId, owner); return; }
  BOOL timedOut = NO;
  NSMutableDictionary *hitInfo = axDescribe(hit, &timedOut);
  if (!hitInfo) {
    CFRelease(hit);
    liveReply(requestId, NO, timedOut ? @"ax_timeout" : @"ax_none", timedOut ? @"The app under that point did not answer in time." : @"The element there did not describe itself.", nil);
    return;
  }
  NSMutableDictionary *chosen = hitInfo;
  int depth = 0;
  if (!axLabelled(hitInfo)) {
    // A bare image or text inside a button: the labelled parent is the
    // thing to name.
    AXUIElementRef node = (AXUIElementRef)CFRetain(hit);
    for (int level = 1; level <= 3 && !timedOut && liveNow() < deadline; level += 1) {
      CFTypeRef parent = NULL;
      AXError parentError = AXUIElementCopyAttributeValue(node, kAXParentAttribute, &parent);
      CFRelease(node);
      node = NULL;
      if (parentError != kAXErrorSuccess || !parent) { timedOut = parentError == kAXErrorCannotComplete; if (parent) CFRelease(parent); break; }
      if (CFGetTypeID(parent) != AXUIElementGetTypeID()) { CFRelease(parent); break; }
      node = (AXUIElementRef)parent;
      NSMutableDictionary *info = axDescribe(node, &timedOut);
      if (!info) break;
      NSString *role = info[@"role"];
      if ([role isEqualToString:@"AXWindow"] || [role isEqualToString:@"AXApplication"] || [role isEqualToString:@"AXSheet"]) break;
      if (axLabelled(info)) { chosen = info; depth = level; break; }
    }
    if (node) CFRelease(node);
  }
  pid_t pid = 0;
  AXUIElementGetPid(hit, &pid);
  CFRelease(hit);
  if (pid > 0) {
    chosen[@"pid"] = @(pid);
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (app.localizedName) chosen[@"appName"] = app.localizedName;
    if (app.bundleIdentifier) chosen[@"bundleId"] = app.bundleIdentifier;
  }
  NSMutableDictionary *extra = [@{ @"element": chosen } mutableCopy];
  if (depth > 0) {
    NSMutableDictionary *original = [NSMutableDictionary dictionary];
    for (NSString *key in @[ @"role", @"subrole", @"value", @"frame" ]) if (hitInfo[key]) original[key] = hitInfo[key];
    extra[@"hit"] = original;
    extra[@"depth"] = @(depth);
  }
  if (timedOut) extra[@"partial"] = @YES;
  liveReply(requestId, YES, nil, nil, extra);
}

// ---------------------------------------------------------------- the front window as text

static CFTypeRef axCopy(AXUIElementRef element, CFStringRef name) {
  CFTypeRef value = NULL;
  if (AXUIElementCopyAttributeValue(element, name, &value) != kAXErrorSuccess) { if (value) CFRelease(value); return NULL; }
  return value;
}

static pid_t axFrontPid(void) {
  NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
  pid_t pid = front.processIdentifier;
  if (!front || [gOwnPids containsObject:@(pid)]) pid = atomic_load(&gLastFrontPid);
  return pid;
}

// The window the user works in: the focused one, else the main one.
static AXUIElementRef axFrontWindow(AXUIElementRef app) {
  for (NSString *name in @[ (__bridge NSString *)kAXFocusedWindowAttribute, (__bridge NSString *)kAXMainWindowAttribute ]) {
    CFTypeRef window = axCopy(app, (__bridge CFStringRef)name);
    if (window && CFGetTypeID(window) == AXUIElementGetTypeID()) return (AXUIElementRef)window;
    if (window) CFRelease(window);
  }
  return NULL;
}

// page: the first web page in it, { url, frame }
typedef struct { NSUInteger max, visited; double until; CGRect clip; BOOL cut, incomplete; NSDictionary *page; } GlideTreeWalk;

static NSString *axPick(NSDictionary *info, NSArray<NSString *> *keys) {
  for (NSString *key in keys) {
    NSString *text = [[info[key] componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
    text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (text.length) return text;
  }
  return @"";
}

// Plain text inside an element without a name of its own (a link, a row).
static void axGather(AXUIElementRef element, int depth, NSMutableArray<NSString *> *words, GlideTreeWalk *walk) {
  if (depth > 4 || words.count >= 6 || liveNow() > walk->until) return;
  CFTypeRef children = axCopy(element, kAXChildrenAttribute);
  if (!children) return;
  if (CFGetTypeID(children) == CFArrayGetTypeID()) {
    CFIndex count = MIN(CFArrayGetCount(children), 12);
    for (CFIndex index = 0; index < count && words.count < 6; index += 1) {
      AXUIElementRef child = (AXUIElementRef)CFArrayGetValueAtIndex(children, index);
      walk->visited += 1;
      NSDictionary *info = axDescribe(child, NULL);
      NSString *text = axPick(info, @[ @"title", @"value", @"description" ]);
      if (text.length) { if (![words containsObject:text]) [words addObject:text]; }
      else axGather(child, depth + 1, words, walk);
    }
  }
  CFRelease(children);
}

static void axWalk(AXUIElementRef element, int depth, NSString *above, NSMutableArray *out, GlideTreeWalk *walk) {
  if (depth > 40) { walk->incomplete = YES; return; }
  if (out.count >= walk->max || walk->visited > 4000 || liveNow() > walk->until) { walk->cut = YES; return; }
  walk->visited += 1;
  NSDictionary *info = axDescribe(element, NULL);
  if (!info) { walk->incomplete = YES; return; }
  NSString *role = [info[@"role"] hasPrefix:@"AX"] ? [info[@"role"] substringFromIndex:2] : info[@"role"] ?: @"";
  NSDictionary *box = info[@"frame"];
  CGRect frame = box ? CGRectMake([box[@"x"] doubleValue], [box[@"y"] doubleValue], [box[@"w"] doubleValue], [box[@"h"] doubleValue]) : CGRectNull;
  // Scrolled out of sight: nothing in it can be seen or clicked.
  if (box && frame.size.width > 0 && frame.size.height > 0 && !CGRectIntersectsRect(frame, walk->clip)) return;
  static NSSet<NSString *> *controls, *texts, *silent;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    controls = [NSSet setWithArray:@[ @"Button", @"Link", @"TextField", @"SearchField", @"TextArea", @"CheckBox", @"RadioButton", @"PopUpButton", @"ComboBox", @"MenuItem", @"MenuButton",
                                      @"Slider", @"Incrementor", @"DisclosureTriangle", @"ColorWell", @"DateField", @"Switch", @"Tab", @"Row", @"Cell" ]];
    texts = [NSSet setWithArray:@[ @"StaticText", @"Heading" ]];
    silent = [NSSet setWithArray:@[ @"ScrollBar", @"ValueIndicator", @"Splitter", @"GrowArea" ]];
  });
  if ([silent containsObject:role]) return;
  if (!walk->page && box && [role isEqualToString:@"WebArea"]) {
    CFTypeRef url = axCopy(element, CFSTR("AXURL"));
    NSString *address = axText(url);
    if (url) CFRelease(url);
    if (address.length) walk->page = @{ @"url": axClip(address, 2000), @"frame": box };
  }
  BOOL control = [controls containsObject:role], text = [texts containsObject:role], image = [role isEqualToString:@"Image"];
  NSString *label = axPick(info, text ? @[ @"value", @"title", @"description" ] : @[ @"title", @"description" ]);
  if (!label.length && [role hasPrefix:@"Text"]) { // only the grey words in it say what it is for
    CFTypeRef grey = axCopy(element, CFSTR("AXPlaceholderValue"));
    label = axText(grey) ?: @"";
    if (grey) CFRelease(grey);
  }
  BOOL container = [role isEqualToString:@"Row"] || [role isEqualToString:@"Cell"];
  BOOL descend = !text && !image;
  if (control && !label.length && ![role hasPrefix:@"Text"]) {
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    axGather(element, 0, words, walk);
    label = [words componentsJoinedByString:@" · "];
    if (!container) descend = NO;
  }
  NSString *value = control && ![label isEqualToString:info[@"value"]] ? axPick(info, @[ @"value" ]) : @"";
  if ([role isEqualToString:@"TextArea"] && [info[@"value"] length] == 200) { // axDescribe has cut it
    CFTypeRef whole = axCopy(element, kAXValueAttribute);
    NSString *all = axText(whole);
    if (whole) CFRelease(whole);
    if (all.length) value = axPick(@{ @"value": axClip(all, 1201) }, @[ @"value" ]);
  }
  BOOL visible = box && frame.size.width >= 2 && frame.size.height >= 2;
  BOOL repeats = text && [above isEqualToString:label];
  if (visible && !repeats && (label.length || value.length || [role hasPrefix:@"Text"]) && (text || image || (control && !container))) {
    NSMutableDictionary *entry = [@{ @"role": role, @"label": axClip(label, 160), @"frame": box } mutableCopy];
    if (value.length) entry[@"value"] = axClip(value, [role isEqualToString:@"TextArea"] ? 1200 : 200);
    if (info[@"disabled"]) entry[@"disabled"] = @YES;
    if ([info[@"subrole"] isEqual:@"AXSearchField"]) entry[@"search"] = @YES;
    [out addObject:entry];
  }
  if (!descend) return;
  CFTypeRef children = [role isEqualToString:@"Table"] || [role isEqualToString:@"Outline"] ? axCopy(element, kAXVisibleRowsAttribute) : NULL;
  if (!children) children = axCopy(element, kAXChildrenAttribute);
  if (!children) return;
  if (CFGetTypeID(children) == CFArrayGetTypeID()) {
    CFIndex count = MIN(CFArrayGetCount(children), 400);
    for (CFIndex index = 0; index < count && !walk->cut; index += 1) axWalk((AXUIElementRef)CFArrayGetValueAtIndex(children, index), depth + 1, label, out, walk);
    if (CFArrayGetCount(children) > count) walk->incomplete = YES;
  }
  CFRelease(children);
}

// Chromium and Electron apps describe their pages only when asked to. YES while that is still new to them.
static BOOL axWake(AXUIElementRef app, pid_t pid) {
  static NSMutableDictionary<NSNumber *, NSNumber *> *asked;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ asked = [NSMutableDictionary dictionary]; });
  @synchronized (asked) {
    NSNumber *at = asked[@(pid)];
    if (at) return liveNow() - at.doubleValue < 3;
    asked[@(pid)] = @(liveNow());
  }
  AXUIElementSetAttributeValue(app, CFSTR("AXManualAccessibility"), kCFBooleanTrue);
  return YES;
}

// The web page in the front window: its address, and whether it has loaded. Between two pages there is none.
static void axPage(id requestId, pid_t wanted) {
  if (!AXIsProcessTrusted()) { liveReply(requestId, NO, @"ax_unavailable", @"Accessibility is not allowed for the input helper.", nil); return; }
  pid_t pid = wanted > 0 ? wanted : axFrontPid();
  if (isPrivatePid(pid)) { privateReply(requestId, pid); return; }
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  AXUIElementSetMessagingTimeout(app, 0.2f);
  axWake(app, pid);
  AXUIElementRef window = axFrontWindow(app);
  NSMutableArray *open = [NSMutableArray array];
  if (window) [open addObject:(__bridge_transfer id)window];
  NSDictionary *page = nil;
  // Level by level: a page lies a few levels down, beside the many buttons of its window.
  double until = liveNow() + 0.1;
  for (NSUInteger at = 0; at < open.count && liveNow() < until && !page; at += 1) {
    AXUIElementRef element = (__bridge AXUIElementRef)open[at];
    CFTypeRef role = axCopy(element, kAXRoleAttribute);
    BOOL web = role && CFEqual(role, CFSTR("AXWebArea"));
    if (role) CFRelease(role);
    if (!web) {
      id inside = (__bridge_transfer id)axCopy(element, kAXChildrenAttribute);
      if ([inside isKindOfClass:NSArray.class]) [open addObjectsFromArray:inside];
      continue;
    }
    CFTypeRef url = axCopy(element, CFSTR("AXURL"));
    NSString *address = axClip(axText(url) ?: @"", 2000);
    id loaded = (__bridge_transfer id)axCopy(element, CFSTR("AXLoaded"));
    BOOL whole = ![loaded isKindOfClass:NSNumber.class] || [loaded boolValue];
    // Until the first word of a page has come, the empty one before it counts as loaded, and has no address.
    page = @{ @"pid": @(pid), @"url": address, @"loaded": @((BOOL)(address.length && whole)) };
    if (url) CFRelease(url);
  }
  CFRelease(app);
  liveReply(requestId, page != nil, page ? nil : @"no_page", page ? nil : @"There is no web page in front.", page ?: @{ @"pid": @(pid) });
}

static void axTree(id requestId, NSUInteger max, double ms, pid_t wanted, BOOL quick) {
  if (!AXIsProcessTrusted()) { liveReply(requestId, NO, @"ax_unavailable", @"Accessibility is not allowed for the input helper.", nil); return; }
  pid_t pid = wanted > 0 ? wanted : axFrontPid();
  if (pid <= 0) { liveReply(requestId, NO, @"ax_none", @"No app is in front.", nil); return; }
  if (isPrivatePid(pid)) { privateReply(requestId, pid); return; }
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  AXUIElementSetMessagingTimeout(app, 0.4f);
  BOOL first = axWake(app, pid);
  AXUIElementRef window = axFrontWindow(app);
  NSRunningApplication *running = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
  if (!window) { CFRelease(app); liveReply(requestId, NO, @"ax_none", [NSString stringWithFormat:@"%@ has no window to read.", running.localizedName ?: @"The front app"], nil); return; }
  NSDictionary *info = axDescribe(window, NULL);
  NSDictionary *box = info[@"frame"];
  NSMutableArray *out = [NSMutableArray array];
  GlideTreeWalk walk = { max, 0, liveNow() + ms / 1000, CGRectInfinite, NO, NO };
  if (box) walk.clip = CGRectMake([box[@"x"] doubleValue], [box[@"y"] doubleValue], [box[@"w"] doubleValue], [box[@"h"] doubleValue]);
  axWalk(window, 0, @"", out, &walk);
  if (!quick && first && out.count < 12 && !walk.cut) {
    usleep(350000); // the page's description is being built now
    [out removeAllObjects];
    walk.visited = 0;
    walk.until = liveNow() + ms / 1000;
    axWalk(window, 0, @"", out, &walk);
  }
  CFRelease(window);
  CFRelease(app);
  NSMutableDictionary *told = [@{ @"app": running.localizedName ?: @"", @"window": info[@"title"] ?: @"", @"elements": out, @"cut": @(walk.cut || (quick && walk.incomplete)), @"pid": @(pid) } mutableCopy];
  told[@"page"] = walk.page;
  liveReply(requestId, YES, nil, nil, told);
}

// Is it macOS's own window for choosing a file, or does one hang on it as a sheet? It has the same name in every app and language.
static BOOL axChooses(AXUIElementRef window) {
  CFTypeRef name = axCopy(window, CFSTR("AXIdentifier")), kids = axCopy(window, kAXChildrenAttribute);
  BOOL is = [axText(name) isEqualToString:@"open-panel"];
  if (name) CFRelease(name);
  if (kids && CFGetTypeID(kids) == CFArrayGetTypeID()) for (id kid in (__bridge NSArray *)kids) {
    if (is) break;
    CFTypeRef role = axCopy((__bridge AXUIElementRef)kid, kAXRoleAttribute);
    if ([axText(role) isEqualToString:@"AXSheet"]) is = axChooses((__bridge AXUIElementRef)kid);
    if (role) CFRelease(role);
  }
  if (kids) CFRelease(kids);
  return is;
}

static void axFocus(id requestId) {
  pid_t pid = AXIsProcessTrusted() ? axFrontPid() : 0;
  if (pid <= 0) { liveReply(requestId, NO, @"ax_unavailable", @"The front app cannot be read.", nil); return; }
  if (isPrivatePid(pid)) { privateReply(requestId, pid); return; }
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  AXUIElementSetMessagingTimeout(app, 0.25f);
  NSMutableDictionary *extra = [NSMutableDictionary dictionary];
  NSRunningApplication *running = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
  if (running.localizedName) extra[@"app"] = running.localizedName;
  extra[@"pid"] = @(pid);
  CFTypeRef focused = axCopy(app, kAXFocusedUIElementAttribute);
  if (focused && CFGetTypeID(focused) == AXUIElementGetTypeID()) extra[@"focused"] = axDescribe((AXUIElementRef)focused, NULL) ?: @{};
  if (focused) CFRelease(focused);
  AXUIElementRef window = axFrontWindow(app);
  if (window) {
    CFTypeRef name = axCopy(window, kAXTitleAttribute);
    NSString *title = axText(name);
    if (name) CFRelease(name);
    if (title.length) extra[@"window"] = axClip(title, 160);
    if (axChooses(window)) extra[@"chooser"] = @YES;
    CFTypeRef button = axCopy(window, kAXDefaultButtonAttribute);
    if (button && CFGetTypeID(button) == AXUIElementGetTypeID()) extra[@"defaultButton"] = axDescribe((AXUIElementRef)button, NULL) ?: @{};
    if (button) CFRelease(button);
    CFRelease(window);
  }
  CFRelease(app);
  liveReply(requestId, YES, nil, nil, extra);
}

// All that stands in the field with the keyboard, and which piece of it is selected. With at and
// length that piece is selected first: exactly these characters, wherever the caret was.
static void axField(NSDictionary *request) {
  id requestId = request[@"id"];
  pid_t pid = (pid_t)numberField(request, @"pid", 0); // QA: an app that is not in front
  if (pid <= 0) pid = AXIsProcessTrusted() ? axFrontPid() : 0;
  if (pid <= 0) { liveReply(requestId, NO, @"ax_unavailable", @"The front app cannot be read.", nil); return; }
  if (isPrivatePid(pid)) { privateReply(requestId, pid); return; }
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  AXUIElementSetMessagingTimeout(app, 0.4f);
  CFTypeRef focused = axCopy(app, kAXFocusedUIElementAttribute);
  CFRelease(app);
  AXUIElementRef field = focused && CFGetTypeID(focused) == AXUIElementGetTypeID() ? (AXUIElementRef)focused : NULL;
  NSDictionary *info = field ? axDescribe(field, NULL) : nil;
  CFTypeRef value = info && ![info[@"subrole"] isEqual:@"AXSecureTextField"] ? axCopy(field, kAXValueAttribute) : NULL;
  NSString *text = value && (CFGetTypeID(value) == CFStringGetTypeID() || CFGetTypeID(value) == CFAttributedStringGetTypeID()) ? axText(value) : nil;
  if (value) CFRelease(value);
  if (!text) { if (focused) CFRelease(focused); liveReply(requestId, NO, @"no_field", @"No text field that can be read has the keyboard. Click into it first.", nil); return; }
  CFRange (^selection)(void) = ^{
    CFRange range = CFRangeMake(-1, 0);
    CFTypeRef now = axCopy(field, kAXSelectedTextRangeAttribute);
    if (now && CFGetTypeID(now) == AXValueGetTypeID()) AXValueGetValue((AXValueRef)now, kAXValueTypeCFRange, &range);
    if (now) CFRelease(now);
    return range;
  };
  CFRange got = selection();
  BOOL asked = request[@"at"] != nil, done = YES;
  if (asked) {
    CFRange wanted = CFRangeMake((CFIndex)numberField(request, @"at", 0), (CFIndex)numberField(request, @"length", 0));
    done = wanted.location >= 0 && wanted.length >= 0 && wanted.location + wanted.length <= (CFIndex)text.length;
    AXValueRef range = done ? AXValueCreate(kAXValueTypeCFRange, &wanted) : NULL;
    if (range) { AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute, range); CFRelease(range); }
    // A browser selects in its own time: what is typed next must not come before that.
    for (double until = liveNow() + 0.4; done; usleep(3000)) {
      got = selection();
      if (got.location == wanted.location && got.length == wanted.length) {
        // Some count other characters than their text has: the words themselves decide.
        CFTypeRef words = wanted.length ? axCopy(field, kAXSelectedTextAttribute) : NULL;
        NSString *there = axText(words);
        if (words) CFRelease(words);
        if (!there.length || [there isEqualToString:[text substringWithRange:NSMakeRange((NSUInteger)wanted.location, (NSUInteger)wanted.length)]]) break;
      }
      if (liveNow() > until) done = NO;
    }
  }
  NSMutableDictionary *extra = [@{ @"text": axClip(text, 20000), @"role": info[@"role"] ?: @"" } mutableCopy];
  if (text.length > 20000) extra[@"cut"] = @YES;
  if (got.location >= 0 && got.length >= 0 && (NSUInteger)(got.location + got.length) <= text.length) { extra[@"at"] = @(got.location); extra[@"length"] = @(got.length); extra[@"selected"] = axClip([text substringWithRange:NSMakeRange((NSUInteger)got.location, (NSUInteger)got.length)], 20000); }
  CFRelease(focused);
  liveReply(requestId, done, done ? nil : @"not_selected", done ? nil : @"This app did not select that piece of its text.", extra);
}

// The front window to a place on its screen: halves, quarters, thirds, the
// whole of it, or minimized, closed and full screen.
static void windowPlace(NSDictionary *request) {
  id requestId = request[@"id"];
  NSString *place = [request[@"place"] isKindOfClass:[NSString class]] ? [request[@"place"] lowercaseString] : @"";
  pid_t pid = AXIsProcessTrusted() ? axFrontPid() : 0;
  if (pid <= 0) { liveReply(requestId, NO, @"ax_unavailable", @"The front app cannot be reached.", nil); return; }
  if (isPrivatePid(pid)) { privateReply(requestId, pid); return; }
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  AXUIElementSetMessagingTimeout(app, 1.0f);
  AXUIElementRef window = axFrontWindow(app);
  if (!window) { CFRelease(app); liveReply(requestId, NO, @"no_window", @"The front app has no window.", nil); return; }
  AXUIElementSetMessagingTimeout(window, 1.0f);
  AXError result = kAXErrorSuccess;
  NSDictionary *extra = nil;
  if ([place isEqualToString:@"minimize"]) result = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute, kCFBooleanTrue);
  else if ([place isEqualToString:@"close"]) {
    CFTypeRef button = axCopy(window, kAXCloseButtonAttribute);
    result = button ? AXUIElementPerformAction((AXUIElementRef)button, kAXPressAction) : kAXErrorNoValue;
    if (button) CFRelease(button);
  } else if ([place isEqualToString:@"fullscreen"]) {
    CFTypeRef now = axCopy(window, CFSTR("AXFullScreen"));
    BOOL on = now && CFGetTypeID(now) == CFBooleanGetTypeID() && CFBooleanGetValue(now);
    if (now) CFRelease(now);
    result = AXUIElementSetAttributeValue(window, CFSTR("AXFullScreen"), on ? kCFBooleanFalse : kCFBooleanTrue);
  } else {
    CGPoint origin = CGPointZero; CGSize size = CGSizeZero;
    CFTypeRef position = axCopy(window, kAXPositionAttribute), extent = axCopy(window, kAXSizeAttribute);
    if (position) { AXValueGetValue((AXValueRef)position, kAXValueTypeCGPoint, &origin); CFRelease(position); }
    if (extent) { AXValueGetValue((AXValueRef)extent, kAXValueTypeCGSize, &size); CFRelease(extent); }
    // The part of the screen that windows may use (menu bar and Dock left out).
    __block CGRect room = CGRectZero;
    CGPoint middle = CGPointMake(origin.x + size.width / 2, origin.y + size.height / 2);
    dispatch_sync(dispatch_get_main_queue(), ^{
      double height = NSScreen.screens.firstObject.frame.size.height;
      for (NSScreen *screen in NSScreen.screens) {
        NSRect visible = screen.visibleFrame, whole = screen.frame;
        CGRect flipped = CGRectMake(visible.origin.x, height - NSMaxY(visible), visible.size.width, visible.size.height);
        CGRect full = CGRectMake(whole.origin.x, height - NSMaxY(whole), whole.size.width, whole.size.height);
        if (CGRectIsEmpty(room) || CGRectContainsPoint(full, middle)) room = flipped;
      }
    });
    NSDictionary<NSString *, NSArray<NSNumber *> *> *parts = @{
      @"left": @[@0, @0, @0.5, @1], @"right": @[@0.5, @0, @0.5, @1], @"top": @[@0, @0, @1, @0.5], @"bottom": @[@0, @0.5, @1, @0.5],
      @"topleft": @[@0, @0, @0.5, @0.5], @"topright": @[@0.5, @0, @0.5, @0.5], @"bottomleft": @[@0, @0.5, @0.5, @0.5], @"bottomright": @[@0.5, @0.5, @0.5, @0.5],
      @"leftthird": @[@0, @0, @(1.0 / 3), @1], @"middlethird": @[@(1.0 / 3), @0, @(1.0 / 3), @1], @"rightthird": @[@(2.0 / 3), @0, @(1.0 / 3), @1],
      @"full": @[@0, @0, @1, @1], @"center": @[@0.15, @0.1, @0.7, @0.8],
    };
    NSArray<NSNumber *> *part = parts[place];
    CGRect wanted;
    if (part) wanted = CGRectMake(room.origin.x + room.size.width * part[0].doubleValue, room.origin.y + room.size.height * part[1].doubleValue, room.size.width * part[2].doubleValue, room.size.height * part[3].doubleValue);
    else if (request[@"w"]) wanted = CGRectMake(numberField(request, @"x", 0), numberField(request, @"y", 0), fmax(120, numberField(request, @"w", 600)), fmax(80, numberField(request, @"h", 400)));
    else { CFRelease(window); CFRelease(app); liveReply(requestId, NO, @"usage", @"Unknown place for the window.", nil); return; }
    wanted = CGRectIntegral(wanted);
    AXValueRef size2 = AXValueCreate(kAXValueTypeCGSize, &wanted.size), origin2 = AXValueCreate(kAXValueTypeCGPoint, &wanted.origin);
    // Size, place, size: an app limits a size to the screen it is on at that moment.
    AXUIElementSetAttributeValue(window, kAXSizeAttribute, size2);
    result = AXUIElementSetAttributeValue(window, kAXPositionAttribute, origin2);
    AXUIElementSetAttributeValue(window, kAXSizeAttribute, size2);
    CFRelease(size2); CFRelease(origin2);
    extra = @{ @"frame": rectJSON(wanted) };
  }
  CFRelease(window);
  CFRelease(app);
  liveReply(requestId, result == kAXErrorSuccess, result == kAXErrorSuccess ? nil : @"window_refused", result == kAXErrorSuccess ? nil : @"This window cannot be changed that way.", extra);
}

// ---------------------------------------------------------------- the menu bar
//
// Every command an app has, read from its menu bar without opening a menu, and pressed by
// itself: exact in every app, language and version. Lists of the user's own things that apps
// keep in menus (recent files, history, bookmarks, open windows) are left out: they stay in
// the app. Nothing of it is written to a file.

static const NSUInteger kMenuMost = 3000;  // items of one app
static const CFIndex kMenuLongest = 150;   // items of one menu; a longer one is a list of things
static NSMutableDictionary<NSNumber *, NSDictionary *> *gMenus; // process -> what was read last

static BOOL menuListsThings(NSString *identifier) {
  static NSRegularExpression *things;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ things = [NSRegularExpression regularExpressionWithPattern:@"^(?!.*clear).*recent|^_?(?:go|open|visit|load|select)(?:to)?(?:history|bookmark)\\w*(?:item|entry|url)|^_?(?:goto|open|visit|load)bookmark:|^makeKeyAndOrderFront:|^_?doServicesMenu" options:NSRegularExpressionCaseInsensitive error:nil]; });
  return identifier.length && [things firstMatchInString:identifier options:0 range:NSMakeRange(0, identifier.length)] != nil;
}

static NSArray *menuKids(AXUIElementRef element) {
  CFArrayRef list = NULL;
  if (AXUIElementCopyAttributeValues(element, kAXChildrenAttribute, 0, kMenuLongest, &list) != kAXErrorSuccess) { if (list) CFRelease(list); return nil; }
  return CFBridgingRelease(list);
}

// What one item says of itself, in one round trip. `kids`: the items of the menu behind it.
static NSMutableDictionary *menuItem(AXUIElementRef element, NSArray **kids, BOOL *silent) {
  static NSArray *names;
  static dispatch_once_t once;
  // Whether it can be used comes first: asked that, the app brings the title up to date as well.
  dispatch_once(&once, ^{ names = @[ @"AXEnabled", @"AXTitle", @"AXIdentifier", @"AXMenuItemCmdChar", @"AXMenuItemCmdModifiers", @"AXMenuItemCmdVirtualKey", @"AXMenuItemMarkChar", @"AXChildren" ]; });
  CFArrayRef got = NULL;
  AXError error = AXUIElementCopyMultipleAttributeValues(element, (__bridge CFArrayRef)names, 0, &got);
  if (error != kAXErrorSuccess || !got) { if (got) CFRelease(got); if (silent && error == kAXErrorCannotComplete) *silent = YES; return nil; }
  NSArray *values = CFBridgingRelease(got);
  NSString *(^text)(NSUInteger) = ^NSString *(NSUInteger at) { return [values[at] isKindOfClass:NSString.class] ? values[at] : nil; };
  NSNumber *(^number)(NSUInteger) = ^NSNumber *(NSUInteger at) { return [values[at] isKindOfClass:NSNumber.class] ? values[at] : nil; };
  if (!text(1).length) return nil; // a line between items
  NSMutableDictionary *info = [@{ @"t": axClip(text(1), 120) } mutableCopy];
  if (text(2).length) info[@"i"] = axClip(text(2), 80);
  if (number(0) && !number(0).boolValue) info[@"off"] = @1;
  if (text(3).length || number(5)) { if (text(3).length) info[@"c"] = text(3); info[@"m"] = number(4) ?: @0; if (number(5)) info[@"k"] = number(5); }
  if (text(6).length) info[@"x"] = text(6);
  NSArray *menu = [values[7] isKindOfClass:NSArray.class] ? values[7] : nil;
  if (menu.count) { info[@"s"] = @1; if (kids && !menuListsThings(info[@"i"])) *kids = menuKids((__bridge AXUIElementRef)menu[0]); }
  return info;
}

static AXUIElementRef menuBarOf(pid_t pid) CF_RETURNS_RETAINED {
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  AXUIElementSetMessagingTimeout(app, 1.0f);
  CFTypeRef bar = axCopy(app, kAXMenuBarAttribute);
  CFRelease(app);
  if (bar && CFGetTypeID(bar) == AXUIElementGetTypeID()) return (AXUIElementRef)bar;
  if (bar) CFRelease(bar);
  return NULL;
}

// Level by level, four items at a time: the time goes into the round trips.
static NSDictionary *readMenus(pid_t pid, double seconds) {
  double begun = liveNow(), deadline = begun + seconds;
  AXUIElementRef bar = menuBarOf(pid);
  if (!bar) return nil;
  NSMutableArray *items = [NSMutableArray array], *level = [NSMutableArray array];
  for (id one in menuKids(bar)) [level addObject:@[ one, @(-1) ]];
  CFRelease(bar);
  __block BOOL cut = NO;
  while (level.count) {
    NSUInteger count = MIN(level.count, kMenuMost - MIN(kMenuMost, items.count));
    if (count < level.count) cut = YES;
    if (!count) break;
    NSMutableArray *read = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger index = 0; index < count; index += 1) [read addObject:NSNull.null];
    const size_t readers = MIN((size_t)4, count);
    dispatch_apply(readers, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t reader) { @autoreleasepool {
      for (NSUInteger index = reader; index < count; index += readers) {
        if (liveNow() > deadline) { cut = YES; return; }
        NSArray *kids = nil;
        BOOL silent = NO;
        NSDictionary *info = menuItem((__bridge AXUIElementRef)level[index][0], &kids, &silent);
        if (silent) { cut = YES; return; }
        if (info) @synchronized (read) { read[index] = @[ info, kids ?: @[] ]; }
      }
    } });
    NSMutableArray *next = [NSMutableArray array];
    for (NSUInteger index = 0; index < count; index += 1) {
      if (read[index] == NSNull.null) continue;
      NSMutableDictionary *info = read[index][0];
      if (menuListsThings(info[@"i"])) continue;
      if ([level[index][1] integerValue] >= 0) info[@"u"] = level[index][1];
      NSNumber *mine = @(items.count);
      [items addObject:info];
      for (id kid in read[index][1]) [next addObject:@[ kid, mine ]];
    }
    level = next;
  }
  if (!items.count) return nil;
  NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
  return @{ @"app": app.bundleURL.lastPathComponent.stringByDeletingPathExtension ?: app.localizedName ?: @"", @"pid": @(pid), @"bundle": app.bundleIdentifier ?: @"",
            @"version": [app.bundleURL ? [NSBundle bundleWithURL:app.bundleURL] : nil objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"", @"items": items, @"cut": @(cut), @"ms": @(round((liveNow() - begun) * 10000) / 10) };
}

// The item at the end of a path of titles, as it is now. `top`: the menu's title in the bar.
// Without that title, the one with the same identifier: "Show Sidebar" that says "Hide Sidebar" now.
static AXUIElementRef menuAt(pid_t pid, NSArray *path, NSString *identifier, NSMutableDictionary *info, AXUIElementRef *top) CF_RETURNS_RETAINED {
  AXUIElementRef bar = menuBarOf(pid);
  if (!bar) return NULL;
  NSArray *level = menuKids(bar);
  CFRelease(bar);
  id found = nil;
  for (NSUInteger depth = 0; depth < path.count; depth += 1) {
    BOOL last = depth + 1 == path.count;
    found = nil;
    id same = nil;
    NSDictionary *foundInfo = nil, *sameInfo = nil;
    NSUInteger others = 0;
    for (id one in level) {
      if (!last) {
        CFTypeRef title = axCopy((__bridge AXUIElementRef)one, kAXTitleAttribute);
        BOOL named = [axClip(axText(title) ?: @"", 120) isEqual:path[depth]];
        if (title) CFRelease(title);
        if (named) { found = one; break; }
        continue;
      }
      NSDictionary *now = menuItem((__bridge AXUIElementRef)one, NULL, NULL);
      if ([now[@"t"] isEqual:path[depth]]) { if (!found || (foundInfo[@"off"] && !now[@"off"])) { found = one; foundInfo = now; } if (!now[@"off"]) break; }
      else if (identifier.length && [now[@"i"] isEqual:identifier]) { same = one; sameInfo = now; others += 1; }
    }
    if (last && !found && others == 1) { found = same; foundInfo = sameInfo; info[@"changed"] = @YES; }
    if (!found) return NULL;
    if (foundInfo) [info addEntriesFromDictionary:foundInfo];
    if (!depth && top) *top = (AXUIElementRef)CFRetain((__bridge CFTypeRef)found);
    if (last) break;
    NSArray *menu = menuKids((__bridge AXUIElementRef)found);
    level = menu.count ? menuKids((__bridge AXUIElementRef)menu[0]) : nil;
  }
  return found ? (AXUIElementRef)CFRetain((__bridge CFTypeRef)found) : NULL;
}

static void menuWork(NSDictionary *request) {
  id requestId = request[@"id"];
  NSString *what = [request[@"do"] isKindOfClass:NSString.class] ? request[@"do"] : @"list";
  if (!AXIsProcessTrusted()) { liveReply(requestId, NO, @"ax_unavailable", @"Accessibility is not allowed for the input helper.", nil); return; }
  pid_t pid = (pid_t)numberField(request, @"pid", 0);
  if (pid <= 0) pid = axFrontPid();
  if (pid <= 0) { liveReply(requestId, NO, @"ax_none", @"No app is in front.", nil); return; }
  if (isPrivatePid(pid)) { @synchronized (gMenus) { [gMenus removeObjectForKey:@(pid)]; } privateReply(requestId, pid); return; }
  if ([what isEqual:@"list"]) {
    NSDictionary *known = nil;
    @synchronized (gMenus) { known = gMenus[@(pid)]; }
    if (known && ![request[@"fresh"] boolValue]) { NSMutableDictionary *reply = [known mutableCopy]; reply[@"cached"] = @YES; liveReply(requestId, YES, nil, nil, reply); return; }
    // An app that is asked for the first time gets itself ready for it, which takes longer.
    NSDictionary *read = readMenus(pid, fmax(0.02, fmin(2, numberField(request, @"ms", known ? 400 : 1300) / 1000)));
    if (!read) { liveReply(requestId, NO, @"no_menu", @"The app in front has no menu bar to read.", nil); return; }
    @synchronized (gMenus) {
      if (gMenus.count >= 12) for (NSNumber *one in gMenus.allKeys) if (![NSRunningApplication runningApplicationWithProcessIdentifier:one.intValue] || gMenus.count >= 24) [gMenus removeObjectForKey:one];
      gMenus[@(pid)] = read;
    }
    liveReply(requestId, YES, nil, nil, read);
    return;
  }
  NSArray *path = [request[@"path"] isKindOfClass:NSArray.class] ? request[@"path"] : @[];
  BOOL press = [what isEqual:@"press"];
  if ((!press && ![what isEqual:@"where"]) || path.count < 2) { liveReply(requestId, NO, @"usage", @"menu needs do: list, press or where, and a path of titles.", nil); return; }
  // Our own window must not be the one that gets the command.
  if (press && atomic_load(&gOwnFront)) activateLastFront(0.5);
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  AXUIElementRef top = NULL, item = menuAt(pid, path, [request[@"i"] isKindOfClass:NSString.class] ? request[@"i"] : nil, info, &top);
  NSMutableDictionary *extra = [@{ @"title": info[@"t"] ?: @"", @"pid": @(pid) } mutableCopy];
  if (info[@"x"]) extra[@"mark"] = info[@"x"];
  if (info[@"off"]) extra[@"off"] = @YES;
  if (!press && top) { NSDictionary *frame = axDescribe(top, NULL)[@"frame"]; if (frame) extra[@"frame"] = frame; }
  if (top) CFRelease(top);
  NSString *name = path.lastObject;
  if (!item) { liveReply(requestId, NO, @"not_found", [NSString stringWithFormat:@"There is no \"%@\" in the menus now.", name], nil); return; }
  if (info[@"changed"]) { CFRelease(item); liveReply(requestId, NO, @"changed", [NSString stringWithFormat:@"It says \"%@\" now, not \"%@\".", info[@"t"], name], extra); return; }
  if (!press) { CFRelease(item); liveReply(requestId, YES, nil, nil, extra); return; }
  BOOL ticked = info[@"x"] && ![info[@"x"] isEqual:@"-"]; // "-": only a part of what is selected
  if ([request[@"want"] isKindOfClass:NSNumber.class] && [request[@"want"] boolValue] == ticked) { CFRelease(item); extra[@"already"] = @YES; liveReply(requestId, YES, nil, nil, extra); return; }
  if (info[@"off"]) { CFRelease(item); liveReply(requestId, NO, @"disabled", [NSString stringWithFormat:@"\"%@\" is greyed out right now.", name], extra); return; }
  if (info[@"s"]) { CFRelease(item); liveReply(requestId, NO, @"submenu", [NSString stringWithFormat:@"\"%@\" is a menu with more in it. Name the item inside.", name], extra); return; }
  atomic_store(&gLastAgentActionAt, liveNow());
  // A command that opens a dialog answers only when the dialog is closed. It was pressed all the same.
  __block AXError result = kAXErrorSuccess;
  dispatch_semaphore_t over = dispatch_semaphore_create(0);
  dispatch_async(gAXQueue, ^{
    AXUIElementSetMessagingTimeout(item, 2);
    result = AXUIElementPerformAction(item, kAXPressAction);
    CFRelease(item);
    dispatch_semaphore_signal(over);
  });
  BOOL done = dispatch_semaphore_wait(over, dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC)) == 0;
  if (done && result != kAXErrorSuccess && result != kAXErrorCannotComplete) { liveReply(requestId, NO, @"menu_refused", [NSString stringWithFormat:@"The app did not take \"%@\".", name], extra); return; }
  if (!done) extra[@"pending"] = @YES;
  liveReply(requestId, YES, nil, nil, extra);
}

// ---------------------------------------------------------------- start

static void startCapture(NSDictionary *request) {
  if (@available(macOS 13.0, *)) {} else {
    liveEmit(@{ @"ev": @"error", @"code": @"unsupported", @"error": @"Live control needs macOS 13 or later." });
    return;
  }
  if (gCapture) {
    liveEmit(@{ @"ev": @"error", @"code": @"already_started", @"error": @"Capture is already running." });
    return;
  }
  double fps = fmax(1, fmin(30, numberField(request, @"fps", 12)));
  double maxEdge = fmax(320, fmin(2560, numberField(request, @"maxEdge", 1280)));
  NSString *directory = [request[@"dir"] isKindOfClass:[NSString class]] ? request[@"dir"] : NSTemporaryDirectory();
  [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
  BOOL all = ![request[@"displays"] isEqual:@"one"];
  CGDirectDisplayID wanted = (CGDirectDisplayID)numberField(request, @"display", 0);
  if (all) {
    atomic_store(&gFocusDisplay, wanted);
  } else if (!wanted) {
    wanted = displayUnderPointer();
    if (!wanted) wanted = CGMainDisplayID();
  }
  // Ink first: the overlay windows must exist when the capture filter is
  // made, so this process can be left out of every picture.
  id cursorOption = request[@"agentCursor"];
  atomic_store(&gCursorEnabled, ([cursorOption isKindOfClass:[NSNumber class]] || [cursorOption isKindOfClass:[NSString class]]) && [cursorOption boolValue]);
  atomic_store(&gCursorTold, [request[@"tellCursor"] isEqual:@YES]);
  if (atomic_load(&gCursorTold)) atomic_store(&gCursorEnabled, false);
  InkRGBA cursorColor = kCursorDefault;
  if (request[@"cursorColor"] && !inkParseColor(request[@"cursorColor"], &cursorColor)) cursorColor = kCursorDefault;
  gCursorColor = cursorColor;
  inkSyncOverlays();
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (GlideOverlay *overlay in gOverlays.allValues) inkTintCursor(overlay.cursor, gCursorColor);
  [CATransaction commit];

  GlideLiveCapture *capture = [[GlideLiveCapture alloc] init];
  capture.directory = directory;
  capture.fps = fps;
  capture.maxEdge = maxEdge;
  capture.quality = fmax(0.2, fmin(0.95, numberField(request, @"quality", 0.55)));
  capture.heartbeat = fmax(0.2, numberField(request, @"heartbeatMs", 1000) / 1000.0);
  capture.allDisplays = all;
  capture.requestedDisplay = wanted;
  capture.excludePids = [request[@"excludePids"] isKindOfClass:[NSArray class]] ? request[@"excludePids"] : @[];
  gPrivateBundles = [request[@"private"] isKindOfClass:[NSArray class]] ? [NSSet setWithArray:request[@"private"]] : nil;
  gOwnPids = [NSSet setWithArray:[capture.excludePids arrayByAddingObject:@(getpid())]];
  startFrontWatch();
  capture.debugExtra = (int)fmax(0, fmin(3, numberField(request, @"debugExtraDisplays", 0)));
  gCapture = capture;
  // Give the new windows a moment to reach the window server before the
  // shareable-content query lists this process.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES completionHandler:^(SCShareableContent *content, NSError *error) {
      if (!content) {
        liveEmit(@{ @"ev": @"error", @"code": @"screen_recording", @"error": error.localizedDescription ?: @"Screen Recording permission is missing." });
        return;
      }
      dispatch_async(capture.framesQueue, ^{ [capture startWithContent:content]; });
    }];
  });
}

// Debounced: macOS reports a reconfiguration as a burst of callbacks.
static unsigned long long gReconfigureToken = 0;

static void displaysReconfigured(CGDirectDisplayID display, CGDisplayChangeSummaryFlags flags, void *info) {
  (void)display; (void)info;
  if (flags & kCGDisplayBeginConfigurationFlag) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    unsigned long long token = ++gReconfigureToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      if (token != gReconfigureToken) return;
      if (gOverlays) inkSyncOverlays();
      [gCapture refreshDisplays];
      uint32_t count = 0;
      CGGetActiveDisplayList(0, NULL, &count);
      liveEmit(@{ @"ev": @"displays", @"count": @(count) });
    });
  });
}

// ---------------------------------------------------------------- main

static void shutdownLive(int code) {
  atomic_fetch_add(&gGeneration, 1);
  dispatch_sync(gInputQueue, ^{ liveReleaseAll(); });
  if (gCapture) [gCapture stopAllWithin:1.5];
  dispatch_sync(gOutQueue, ^{ fflush(stdout); });
  exit(code);
}

static void handleSignal(int signal) {
  (void)signal;
  dispatch_async(dispatch_get_main_queue(), ^{ shutdownLive(0); });
}

// ── Apps, addresses, media and volume ────────────────────────────────────
// Plain Mac work that needs no picture (src/hands.js). Each answers when it is
// really done: an opened app is in front, a closed one is gone.

static NSRunningApplication *runningNamed(NSString *name) {
  NSRunningApplication *quiet = nil; // one that lives in the menu bar
  for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
    if (app.activationPolicy == NSApplicationActivationPolicyProhibited) continue;
    NSString *file = app.bundleURL.lastPathComponent.stringByDeletingPathExtension;
    if ([app.localizedName caseInsensitiveCompare:name] != NSOrderedSame && !(file && [file caseInsensitiveCompare:name] == NSOrderedSame)) continue;
    if (app.activationPolicy == NSApplicationActivationPolicyRegular) return app;
    if ([app.bundleURL.path containsString:@"/Applications/"]) quiet = quiet ?: app;
  }
  return quiet;
}

static void until(NSTimeInterval seconds, BOOL (^done)(void), void (^then)(BOOL ok)) {
  if (done()) { then(YES); return; }
  if (seconds <= 0) { then(NO); return; }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.012 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ until(seconds - 0.012, done, then); });
}

static void cameToFront(id requestId, NSRunningApplication *app, NSError *error) {
  if (!app) { liveReply(requestId, NO, @"open_failed", error.localizedDescription ?: @"It did not open.", nil); return; }
  until(3, ^BOOL { return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == app.processIdentifier; }, ^(BOOL ok) {
    if (!ok) [app activateWithOptions:NSApplicationActivateAllWindows];
    liveReply(requestId, YES, nil, nil, @{ @"app": app.localizedName ?: @"", @"pid": @(app.processIdentifier), @"front": @(ok) });
  });
}

// The apps that are open, the front one first; what is private stays unnamed.
static void openApps(id requestId) {
  NSMutableArray *apps = [NSMutableArray array];
  for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
    if (app.activationPolicy != NSApplicationActivationPolicyRegular || isPrivateBundle(app.bundleIdentifier)) continue;
    id kind = app.bundleURL ? [NSBundle bundleWithURL:app.bundleURL].infoDictionary[@"LSApplicationCategoryType"] : nil;
    NSDictionary *one = @{ @"name": app.bundleURL.lastPathComponent.stringByDeletingPathExtension ?: app.localizedName ?: @"", @"kind": [kind isKindOfClass:NSString.class] ? [kind componentsSeparatedByString:@"."].lastObject : @"" };
    if (app.active) [apps insertObject:one atIndex:0]; else [apps addObject:one];
  }
  liveReply(requestId, YES, nil, nil, @{ @"apps": apps });
}

static void appWork(NSDictionary *request) {
  id requestId = request[@"id"];
  NSString *what = request[@"do"], *name = [request[@"name"] isKindOfClass:NSString.class] ? request[@"name"] : @"";
  dispatch_async(dispatch_get_main_queue(), ^{
    if ([what isEqual:@"browser"]) {
      NSURL *own = [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:[NSURL URLWithString:@"https://example.com"]];
      liveReply(requestId, YES, nil, nil, @{ @"app": own.lastPathComponent.stringByDeletingPathExtension ?: @"" });
      return;
    }
    if ([what isEqual:@"list"]) { openApps(requestId); return; }
    if ([what isEqual:@"front"]) {
      NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
      CGEventRef mouse = CGEventCreate(NULL);
      CGPoint at = CGEventGetLocation(mouse);
      CFRelease(mouse);
      liveReply(requestId, YES, nil, nil, @{ @"app": front.bundleURL.lastPathComponent.stringByDeletingPathExtension ?: front.localizedName ?: @"", @"pid": @(front.processIdentifier), @"mouse": @{ @"x": @(at.x), @"y": @(at.y) } });
      return;
    }
    NSRunningApplication *app = runningNamed(name);
    if ([what isEqual:@"open"]) {
      NSString *path = [request[@"path"] isKindOfClass:NSString.class] ? request[@"path"] : nil;
      NSURL *url = path.length ? [NSURL fileURLWithPath:path] : app.bundleURL;
      if (!url) { liveReply(requestId, NO, @"app_missing", [NSString stringWithFormat:@"There is no app called \"%@\" on this Mac.", name], nil); return; }
      NSWorkspaceOpenConfiguration *how = [NSWorkspaceOpenConfiguration configuration];
      how.activates = YES;
      // Also for an app that runs: it shows its window again when it has none.
      [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:how completionHandler:^(NSRunningApplication *opened, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ cameToFront(requestId, opened, error); });
      }];
      return;
    }
    if (!app) { liveReply(requestId, YES, nil, nil, @{ @"already": @YES }); return; } // it does not run
    if ([what isEqual:@"hide"]) { liveReply(requestId, [app hide], @"hide_failed", @"It could not be hidden.", nil); return; }
    // The app may ask about unsaved work. Then it stays, and the user decides.
    if ([request[@"force"] boolValue]) [app forceTerminate]; else [app terminate];
    until(2.5, ^BOOL { return app.terminated; }, ^(BOOL gone) { liveReply(requestId, gone, gone ? nil : @"still_open", gone ? nil : [NSString stringWithFormat:@"%@ is still open. It may be asking about unsaved work.", name], nil); });
  });
}

static void openAddress(NSDictionary *request) {
  id requestId = request[@"id"];
  NSURL *url = [request[@"url"] isKindOfClass:NSString.class] ? ([request[@"url"] hasPrefix:@"/"] ? [NSURL fileURLWithPath:request[@"url"]] : [NSURL URLWithString:request[@"url"]]) : nil;
  if (!url || !([@[ @"https", @"http", @"file", @"x-apple.systempreferences" ] containsObject:url.scheme.lowercaseString ?: @""])) { liveReply(requestId, NO, @"usage", @"That is no address Glide opens.", nil); return; }
  dispatch_async(dispatch_get_main_queue(), ^{
    NSWorkspaceOpenConfiguration *how = [NSWorkspaceOpenConfiguration configuration];
    how.activates = YES;
    void (^done)(NSRunningApplication *, NSError *) = ^(NSRunningApplication *app, NSError *error) { dispatch_async(dispatch_get_main_queue(), ^{ cameToFront(requestId, app, error); }); };
    NSString *path = [request[@"path"] isKindOfClass:NSString.class] ? request[@"path"] : nil;
    if (path.length) [NSWorkspace.sharedWorkspace openURLs:@[ url ] withApplicationAtURL:[NSURL fileURLWithPath:path] configuration:how completionHandler:done];
    else [NSWorkspace.sharedWorkspace openURL:url configuration:how completionHandler:done];
  });
}

static void mediaKey(NSDictionary *request) {
  NSDictionary *keys = @{ @"play": @16, @"pause": @16, @"toggle": @16, @"next": @17, @"previous": @18 };
  NSNumber *key = keys[request[@"key"] ?: @""];
  if (!key) { liveReply(request[@"id"], NO, @"usage", @"media needs play, pause, toggle, next or previous.", nil); return; }
  // The key on the keyboard goes to and fro: "play" would pause what plays already. macOS
  // also knows play and pause as two orders, which can be given twice without harm.
  static Boolean (*order)(int, id) = NULL;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    void *media = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    if (media) order = (Boolean (*)(int, id))dlsym(media, "MRMediaRemoteSendCommand");
  });
  NSDictionary *orders = @{ @"play": @0, @"pause": @1 };
  NSNumber *exact = orders[request[@"key"]];
  if (exact && order && order(exact.intValue, nil)) { liveReply(request[@"id"], YES, nil, nil, nil); return; }
  dispatch_async(dispatch_get_main_queue(), ^{
    for (int down = 1; down >= 0; down -= 1) {
      NSInteger flags = down ? 0xA : 0xB;
      NSEvent *event = [NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint modifierFlags:(NSEventModifierFlags)(flags << 8) timestamp:0 windowNumber:0 context:nil subtype:8 data1:(key.integerValue << 16) | (flags << 8) data2:-1];
      CGEventPost(kCGHIDEventTap, event.CGEvent);
    }
    liveReply(request[@"id"], YES, nil, nil, nil);
  });
}

// {"set":0-100} {"by":±n} {"mute":true|false}; answers with what it is now.
static void volumeWork(NSDictionary *request) {
  AudioObjectID device = kAudioObjectUnknown;
  UInt32 size = sizeof(device);
  AudioObjectPropertyAddress at = { kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
  AudioObjectGetPropertyData(kAudioObjectSystemObject, &at, 0, NULL, &size, &device);
  AudioObjectPropertyAddress loud = { kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain }, quiet = { kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain };
  Float32 now = 0;
  UInt32 mute = 0;
  size = sizeof(now);
  OSStatus status = AudioObjectGetPropertyData(device, &loud, 0, NULL, &size, &now);
  if (status == noErr && (request[@"set"] || request[@"by"])) {
    now = fminf(1, fmaxf(0, request[@"set"] ? [request[@"set"] floatValue] / 100 : now + [request[@"by"] floatValue] / 100));
    status = AudioObjectSetPropertyData(device, &loud, 0, NULL, sizeof(now), &now);
    AudioObjectSetPropertyData(device, &quiet, 0, NULL, sizeof(mute), &mute);
  } else if (request[@"mute"]) {
    mute = [request[@"mute"] boolValue];
    status = AudioObjectSetPropertyData(device, &quiet, 0, NULL, sizeof(mute), &mute);
  }
  liveReply(request[@"id"], status == noErr, status == noErr ? nil : @"no_volume", status == noErr ? nil : @"This sound output has no volume Glide can set.", @{ @"volume": @(lroundf(now * 100)) });
}

// With "text" (and "html") it puts that there first.
static void clipboard(NSDictionary *request) {
  dispatch_async(dispatch_get_main_queue(), ^{
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    if ([request[@"text"] isKindOfClass:[NSString class]]) {
      [board clearContents];
      [board setString:request[@"text"] forType:NSPasteboardTypeString];
      if ([request[@"html"] isKindOfClass:[NSString class]]) [board setString:request[@"html"] forType:NSPasteboardTypeHTML];
    }
    NSInteger count = board.changeCount;
    // What a password manager copies is marked, and stays here.
    BOOL secret = [board.types containsObject:@"org.nspasteboard.ConcealedType"];
    NSString *text = secret ? @"" : [board stringForType:NSPasteboardTypeString] ?: @"";
    // Half of a character that takes two places is no text JSON can carry.
    NSString *part = text.length > 200000 ? [text substringToIndex:[text rangeOfComposedCharacterSequenceAtIndex:200000].location] : text;
    NSString *html = secret ? nil : [board stringForType:NSPasteboardTypeHTML];
    if (html.length > 4000000) html = nil;
    liveReply(request[@"id"], YES, nil, nil, @{ @"count": @(count), @"text": part, @"html": html ?: @"", @"length": @(text.length), @"types": board.types ?: @[] });
  });
}

static void handleLine(NSData *line) {
  NSDictionary *request = [NSJSONSerialization JSONObjectWithData:line options:0 error:nil];
  if (![request isKindOfClass:[NSDictionary class]] || ![request[@"op"] isKindOfClass:[NSString class]]) {
    liveEmit(@{ @"ev": @"error", @"code": @"invalid_request", @"error": @"Each line must be a JSON object with op." });
    return;
  }
  NSString *op = request[@"op"];
  if ([op isEqualToString:@"start"]) {
    gTextDelayUs = (useconds_t)fmax(0, fmin(20000, numberField(request, @"textDelayUs", 250)));
    dispatch_async(dispatch_get_main_queue(), ^{ startCapture(request); });
    return;
  }
  if ([op isEqualToString:@"arm"]) { atomic_store(&gArmed, [request[@"on"] boolValue]); liveReply(request[@"id"], YES, nil, nil, nil); return; }
  if ([op isEqualToString:@"cancel"]) { liveCancel(); liveReply(request[@"id"], YES, nil, nil, nil); return; }
  // The answer to an open question was spoken: the same as its keys.
  if ([op isEqualToString:@"decide"]) {
    int expected = 1;
    BOOL taken = atomic_compare_exchange_strong(&gReviewState, &expected, [request[@"yes"] isEqual:@YES] ? 2 : 3);
    liveReply(request[@"id"], taken, taken ? nil : @"no_question", taken ? nil : @"Nothing is being asked.", nil);
    return;
  }
  if ([op isEqualToString:@"config"]) {
    if (request[@"textDelayUs"]) {
      useconds_t delay = (useconds_t)fmax(0, fmin(20000, numberField(request, @"textDelayUs", 250)));
      dispatch_async(gInputQueue, ^{ gTextDelayUs = delay; });
    }
    liveReply(request[@"id"], YES, nil, nil, nil);
    return;
  }
  if ([op isEqualToString:@"focusDisplay"]) {
    GlideLiveCapture *capture = gCapture;
    if (!capture) { liveReply(request[@"id"], NO, @"not_started", @"Start the capture first.", nil); return; }
    [capture focus:(CGDirectDisplayID)fmax(0, numberField(request, @"displayId", 0)) reply:request[@"id"]];
    return;
  }
  if ([op isEqualToString:@"axAt"]) {
    id requestId = request[@"id"];
    double x = numberField(request, @"x", NAN), y = numberField(request, @"y", NAN);
    if (!isfinite(x) || !isfinite(y)) { liveReply(requestId, NO, @"usage", @"axAt needs x and y in desktop points.", nil); return; }
    dispatch_async(gAXQueue, ^{ @autoreleasepool { axProbe(requestId, x, y); } });
    return;
  }
  if ([op isEqualToString:@"tree"] || [op isEqualToString:@"focus"]) {
    id requestId = request[@"id"];
    BOOL tree = [op isEqualToString:@"tree"], quick = [request[@"quick"] boolValue];
    NSUInteger max = (NSUInteger)fmax(10, fmin(600, numberField(request, @"max", 220)));
    double ms = fmax(100, fmin(3000, numberField(request, @"ms", 700)));
    pid_t pid = (pid_t)numberField(request, @"pid", 0); // QA: an app that is not in front
    dispatch_async(gAXQueue, ^{ @autoreleasepool { if (tree) axTree(requestId, max, ms, pid, quick); else axFocus(requestId); } });
    return;
  }
  if ([op isEqualToString:@"page"]) { dispatch_async(gAXQueue, ^{ @autoreleasepool { axPage(request[@"id"], (pid_t)numberField(request, @"pid", 0)); } }); return; }
  if ([op isEqualToString:@"field"]) { dispatch_async(gAXQueue, ^{ @autoreleasepool { axField(request); } }); return; }
  if ([op isEqualToString:@"private"]) {
    gPrivateBundles = [request[@"apps"] isKindOfClass:[NSArray class]] ? [NSSet setWithArray:request[@"apps"]] : nil;
    liveReply(request[@"id"], YES, nil, nil, nil);
    return;
  }
  if ([op isEqualToString:@"app"]) { appWork(request); return; }
  if ([op isEqualToString:@"address"]) { openAddress(request); return; }
  if ([op isEqualToString:@"media"]) { mediaKey(request); return; }
  if ([op isEqualToString:@"volume"]) { volumeWork(request); return; }
  if ([op isEqualToString:@"clipboard"]) { clipboard(request); return; }
  if ([op isEqualToString:@"menu"]) { dispatch_async(gAXQueue, ^{ @autoreleasepool { menuWork(request); } }); return; }
  if ([op isEqualToString:@"window"]) { dispatch_async(gAXQueue, ^{ @autoreleasepool { windowPlace(request); } }); return; }
  if ([op isEqualToString:@"captureKeys"]) { captureKeys(request[@"id"], [request[@"on"] boolValue]); return; }
  if ([op isEqualToString:@"activateLast"]) {
    id requestId = request[@"id"];
    dispatch_async(gAXQueue, ^{ BOOL ok = activateLastFront(1.0); liveReply(requestId, ok, ok ? nil : @"not_front", ok ? nil : @"The app did not come to the front.", nil); });
    return;
  }
  if ([op isEqualToString:@"fly"]) {
    CGPoint to = CGPointMake(numberField(request, @"x", NAN), numberField(request, @"y", NAN));
    if (!isfinite(to.x) || !isfinite(to.y)) { liveReply(request[@"id"], NO, @"usage", @"fly needs x and y in desktop points.", nil); return; }
    inkCursorFly(to, fmin(2000, fmax(0, numberField(request, @"ms", 300))));
    liveReply(request[@"id"], YES, nil, nil, nil);
    return;
  }
  if ([op isEqualToString:@"cursorAngle"]) {
    double degrees = fmax(-360, fmin(360, numberField(request, @"deg", 0)));
    dispatch_async(dispatch_get_main_queue(), ^{
      inkEnsureOverlays();
      for (GlideOverlay *overlay in gOverlays.allValues) overlay.cursor.transform = CATransform3DMakeRotation(-degrees * M_PI / 180, 0, 0, 1);
    });
    liveReply(request[@"id"], YES, nil, nil, nil);
    return;
  }
  if ([@[ @"zoom", @"words", @"record", @"recordStop" ] containsObject:op]) {
    GlideLiveCapture *capture = gCapture;
    id requestId = request[@"id"];
    if (!capture) { liveReply(requestId, NO, @"not_started", @"Start the capture first.", nil); return; }
    CGRect area = CGRectMake(numberField(request, @"x", 0), numberField(request, @"y", 0), numberField(request, @"w", 0), numberField(request, @"h", 0));
    if ([op isEqualToString:@"record"]) [capture record:request];
    else if ([op isEqualToString:@"recordStop"]) [capture stopRecording:requestId];
    else if ([op isEqualToString:@"words"]) [capture words:area find:[request[@"find"] isKindOfClass:[NSString class]] ? request[@"find"] : @"" reply:requestId];
    else [capture zoom:area maxEdge:fmax(320, fmin(2400, numberField(request, @"maxEdge", 1400))) reply:requestId];
    return;
  }
  if ([op isEqualToString:@"draw"] || [op isEqualToString:@"erase"]) {
    BOOL draw = [op isEqualToString:@"draw"];
    id replyId = request[@"rid"];
    dispatch_async(dispatch_get_main_queue(), ^{
      NSString *error = nil;
      NSDictionary *extra = draw ? inkDraw(request, &error) : inkErase(request[@"id"]);
      if (replyId) liveReply(replyId, extra != nil, extra ? nil : @"bad_draw", error, extra);
      else if (!extra) liveEmit(@{ @"ev": @"error", @"code": @"bad_draw", @"error": error ?: @"Could not draw.", @"drawId": inkIdString(request[@"id"]) ?: [NSNull null] });
    });
    return;
  }
  if ([op isEqualToString:@"inkState"]) {
    id requestId = request[@"id"];
    // QA only: "debugCursor":[x,y] shows the agent cursor there without
    // posting any input.
    CGPoint cursorAt;
    if (request[@"debugCursor"] && inkPoint(request[@"debugCursor"], &cursorAt)) inkCursorTouch(cursorAt, NO);
    dispatch_async(dispatch_get_main_queue(), ^{ liveReply(requestId, YES, nil, nil, inkState()); });
    return;
  }
  unsigned long long generation = atomic_load(&gGeneration);
  dispatch_async(gInputQueue, ^{ executeInput(request, generation); });
}

static void *stdinReader(void *unused) {
  (void)unused;
  NSMutableData *pending = [NSMutableData data];
  char chunk[16384];
  for (;;) {
    ssize_t count = read(STDIN_FILENO, chunk, sizeof(chunk));
    if (count < 0 && errno == EINTR) continue;
    if (count <= 0) break;
    [pending appendBytes:chunk length:(NSUInteger)count];
    for (;;) {
      const char *bytes = pending.bytes;
      const char *newline = memchr(bytes, '\n', pending.length);
      if (!newline) break;
      NSUInteger length = (NSUInteger)(newline - bytes);
      if (length) @autoreleasepool { handleLine([pending subdataWithRange:NSMakeRange(0, length)]); }
      [pending replaceBytesInRange:NSMakeRange(0, length + 1) withBytes:NULL length:0];
    }
    if (pending.length > 1024 * 1024) [pending setLength:0];
  }
  dispatch_async(dispatch_get_main_queue(), ^{ shutdownLive(0); });
  return NULL;
}

// For tests: menus are read and pressed in the app a test names, and the system shortcuts told.
// No key, no click and no event tap.
static int menusOnly(void) {
  gOutQueue = dispatch_queue_create("glide.live.out", DISPATCH_QUEUE_SERIAL);
  gAXQueue = dispatch_queue_create("glide.live.ax", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_CONCURRENT, QOS_CLASS_USER_INITIATED, 0));
  gMenus = [NSMutableDictionary dictionary];
  AXUIElementRef system = AXUIElementCreateSystemWide();
  AXUIElementSetMessagingTimeout(system, 0.3f);
  CFRelease(system);
  liveEmit(@{ @"ev": @"ready", @"pid": @(getpid()), @"accessibility": @(AXIsProcessTrusted()) });
  char *line = NULL;
  size_t room = 0;
  for (ssize_t length; (length = getline(&line, &room, stdin)) > 0;) @autoreleasepool {
    NSMutableDictionary *request = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:line length:(NSUInteger)length] options:NSJSONReadingMutableContainers error:nil];
    if (![request isKindOfClass:NSDictionary.class]) continue;
    NSString *op = request[@"op"];
    request[@"tell"] = @YES;
    if ([op isEqual:@"private"]) { gPrivateBundles = [NSSet setWithArray:request[@"apps"] ?: @[]]; liveReply(request[@"id"], YES, nil, nil, nil); }
    else if ([op isEqual:@"menu"] && [request[@"pid"] intValue] > 0) menuWork(request);
    else if ([op isEqual:@"field"] && [request[@"pid"] intValue] > 0) axField(request);
    else if ([op isEqual:@"page"] && [request[@"pid"] intValue] > 0) axPage(request[@"id"], [request[@"pid"] intValue]);
    else if ([op isEqual:@"tree"] && [request[@"pid"] intValue] > 0) axTree(request[@"id"], 220, 700, [request[@"pid"] intValue], YES);
    else if ([op isEqual:@"symbolic"]) liveSymbolic(request);
    else if ([op isEqual:@"space"]) goToSpace(request, 0);
    else if ([op isEqual:@"app"] && [request[@"do"] isEqual:@"list"]) openApps(request[@"id"]);
    else liveReply(request[@"id"], NO, @"unknown_op", @"Only menu, field, page and tree with a pid, symbolic, space, private and the list of open apps here.", nil);
  }
  dispatch_sync(gOutQueue, ^{ fflush(stdout); });
  return 0;
}

static int liveDeskRun(int argc, const char *argv[]) {
  (void)argc; (void)argv;
  gMenus = [NSMutableDictionary dictionary];
  gOutQueue = dispatch_queue_create("glide.live.out", DISPATCH_QUEUE_SERIAL);
  gInputQueue = dispatch_queue_create("glide.live.input", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
  gAXQueue = dispatch_queue_create("glide.live.ax", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_CONCURRENT, QOS_CLASS_USER_INITIATED, 0));
  gReadQueue = dispatch_queue_create("glide.live.read", DISPATCH_QUEUE_SERIAL);
  gHeldKeys = [NSMutableSet set];
  gSource = CGEventSourceCreate(kCGEventSourceStatePrivate);
  signal(SIGPIPE, SIG_IGN);
  signal(SIGTERM, handleSignal);
  signal(SIGINT, handleSignal);
  signal(SIGHUP, handleSignal);
  [NSApplication sharedApplication];
  [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
  AXUIElementRef system = AXUIElementCreateSystemWide();
  AXUIElementSetMessagingTimeout(system, 0.3f); // process-wide: no probe waits longer
  CFRelease(system);
  startUserWatch();
  hiddenKeysWatch(liveHiddenKeyWanted, liveHiddenKeyPressed, YES);
  CGDisplayRegisterReconfigurationCallback(displaysReconfigured, NULL);
  pthread_t reader;
  pthread_create(&reader, NULL, stdinReader, NULL);
  pthread_detach(reader);
  liveEmit(@{ @"ev": @"ready", @"pid": @(getpid()), @"accessibility": @(AXIsProcessTrusted()) });
  // Never returns: a hot key that arrives stops the run loop it lands in.
  for (;;) CFRunLoopRun();
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    if (argc == 2 && strcmp(argv[1], "warm") == 0) return warmReading();
    if (argc == 2 && strcmp(argv[1], "access") == 0) { // what macOS allows, without asking for it
      printf("{\"screen\":%s,\"accessibility\":%s}\n", CGPreflightScreenCaptureAccess() ? "true" : "false", AXIsProcessTrusted() ? "true" : "false");
      return 0;
    }
    if (argc == 2 && strcmp(argv[1], "menus") == 0) return menusOnly();
    if (argc == 3 && strcmp(argv[1], "colour") == 0) { // the colour of a picture in a file, for the test
      CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:@(argv[2])], NULL);
      CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
      NSDictionary *found = image ? mostColour(image) : @{};
      if (image) CGImageRelease(image);
      if (source) CFRelease(source);
      puts([[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:found options:0 error:NULL] encoding:NSUTF8StringEncoding].UTF8String);
      return 0;
    }
    return liveDeskRun(argc, argv);
  }
}
