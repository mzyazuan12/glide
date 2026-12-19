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
//    "displays":"all"|"one","agentCursor":false,"cursorColor":"#7c5cff",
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
//   immediate (not queued behind input):
//   {"id":"18","op":"axAt","x":..,"y":..}               accessibility element at a point
//   {"op":"draw","id":"a","shape":"label","x":..,"y":..,"text":"..","color":"red","size":15,"rid":"19"}
//   {"op":"draw","id":"b","shape":"line"|"arrow","x1":..,"y1":..,"x2":..,"y2":..,"color":..,"width":4}
//   {"op":"draw","id":"c","shape":"circle","cx":..,"cy":..,"r":..,"color":..,"width":4,"fill":true|"#rrggbbaa"}
//   {"op":"draw","id":"d","shape":"rect","x1":..,"y1":..,"x2":..,"y2":..,"color":..,"width":4,"fill":..}
//   {"op":"draw","id":"e","shape":"polyline","points":[[x,y],...],"color":..,"width":4}
//   {"op":"erase","id":"a","rid":"20"}                  omit id: erase everything
//      draw/erase: `id` names the drawing; they answer only when `rid` is given.
//   {"id":"21","op":"inkState"}                         overlay diagnostics (QA: "debugCursor":[x,y])
// stdout (one JSON object per line):
//   {"ev":"ready","pid":..,"accessibility":0|1}
//   {"ev":"started","display":{id,x,y,w,h,scale},"picture":{"w":..,"h":..},"fps":..,
//    "mode":"all"|"one","displays":[{id,x,y,w,h,scale}],"main":id,"layout":[...],"selfExcluded":bool}
//   {"ev":"frame","seq":n,"path":"...","t":s,"w":..,"h":..,"change":f,"spot":{x,y,w,h,pixels}|null,"cursor":{x,y},"main":id,
//    "layout":[{"displayId":..,"kind":"main"|"thumb","rect":{x,y,w,h},"bounds":{x,y,w,h},"stale":bool,"pointer":bool}]}
//      rect: picture pixels; bounds: desktop points (CGDisplayBounds).
//   {"ev":"user","kind":"mouse|click|key|scroll","t":s}
//   {"ev":"escape2","t":s}
//   {"id":"7","ok":true,"t":s} | {"id":"7","ok":false,"code":"...","error":"..."}
//      review: {"ok":true,"result":"continue"|"elapsed"} | {"ok":false,"code":"review_cancelled"|"cancelled"}
//      axAt: {"ok":true,"element":{role,subrole,title,description,value,help,frame,appName,bundleId,pid}}
//      draw: {"id":rid,"ok":true,"drawId":"a","visible":bool,"drawings":n}
//   {"ev":"error","code":"...","error":"..."}


#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <stdatomic.h>
#include <math.h>
#include <pthread.h>
#include <signal.h>
#include <stdlib.h>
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
static atomic_bool gPointerBusy = false;       // a move, click, drag or scroll is running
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
static void inkShowReview(CGPoint point, double ms, NSString *label, unsigned long long token);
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
  } else {
    if (modifier) gHeldFlags &= ~modifier;
    postKeyEvent(code, NO, gHeldFlags);
    [gHeldKeys removeObject:@(code)];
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

// Shows the review prompt and waits for Tab (go), Escape (stop), the time
// limit, or other user input (takeover). Runs on the input queue, so later
// input waits for it.
static void liveReview(NSDictionary *request, unsigned long long generation) {
  id requestId = request[@"id"];
  CGPoint point = CGPointMake(numberField(request, @"x", NAN), numberField(request, @"y", NAN));
  if (!isfinite(point.x) || !isfinite(point.y) || !pointOnSomeDisplay(point)) {
    liveReply(requestId, NO, @"off_display", @"Review point is outside every display.", nil);
    return;
  }
  double ms = fmax(500, fmin(15000, numberField(request, @"ms", 3000)));
  NSString *label = [request[@"label"] isKindOfClass:[NSString class]]
    ? [request[@"label"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
  if (!label.length) label = @"About to act here";
  if (label.length > 160) label = [[label substringToIndex:159] stringByAppendingString:@"…"];
  static unsigned long long serial = 0;
  unsigned long long token = ++serial;
  double started = liveNow(), until = started + ms / 1000.0;
  atomic_store(&gReviewState, 1);
  reviewTapEnable(YES);
  inkShowReview(point, ms, label, token);
  BOOL interrupted = NO;
  while (atomic_load(&gReviewState) == 1) {
    if (atomic_load(&gGeneration) != generation) { interrupted = YES; break; }
    if (liveNow() >= until) break;
    usleep(4000);
  }
  int outcome = atomic_exchange(&gReviewState, 0);
  inkClearReview(token);
  reviewTapEnable(NO);
  NSDictionary *waited = @{ @"waitedMs": @(llround((liveNow() - started) * 1000.0)) };
  if (outcome == 3) {
    liveReply(requestId, NO, @"review_cancelled", @"The user pressed Escape: do not do this.", waited);
  } else if (outcome == 2) {
    NSMutableDictionary *extra = [waited mutableCopy]; extra[@"result"] = @"continue";
    liveReply(requestId, YES, nil, nil, extra);
  } else if (interrupted) {
    liveReply(requestId, NO, @"cancelled", @"The user took over during the review.", waited);
  } else {
    NSMutableDictionary *extra = [waited mutableCopy]; extra[@"result"] = @"elapsed";
    liveReply(requestId, YES, nil, nil, extra);
  }
}

static void runInput(NSDictionary *request, unsigned long long generation);

static void executeInput(NSDictionary *request, unsigned long long generation) {
  BOOL pointer = [@[@"move", @"moveRel", @"down", @"up", @"click", @"scroll", @"review"] containsObject:request[@"op"] ?: @""];
  atomic_store(&gPointerBusy, pointer);
  runInput(request, generation);
  atomic_store(&gPointerBusy, false);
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
  if ([op isEqualToString:@"click"]) {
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

static void noteUser(NSString *kind) {
  if (!atomic_load(&gArmed)) return;
  double now = liveNow();
  // Moving the mouse stops what uses the pointer. Typing, keys and pauses go
  // on: the two do not meet, and the caller decides about the next click.
  BOOL meets = ![kind isEqualToString:@"mouse"] || atomic_load(&gPointerBusy) || gHeldButtons;
  if (meets) {
    atomic_fetch_add(&gGeneration, 1);
    dispatch_async(gInputQueue, ^{ liveReleaseAll(); });
  }
  if (now - gLastUserReport < 0.2) return;
  gLastUserReport = now;
  liveEmit(@{ @"ev": @"user", @"kind": kind, @"t": @(now) });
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

// Keeps the review's Tab/Escape (and their key-ups and repeats) from
// reaching the front app. Enabled only while a review is pending.
static CGEventRef reviewTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *info) {
  (void)proxy; (void)info;
  if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
    if (gReviewTap && (atomic_load(&gReviewState) != 0 || gSwallowedKeys)) CGEventTapEnable(gReviewTap, true);
    return event;
  }
  if (CGEventGetIntegerValueField(event, kCGEventSourceUserData) == kLiveSyntheticTag) return event;
  CGKeyCode code = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
  uint32_t bit = code == 48 ? 1u : code == 53 ? 2u : 0u;
  if (!bit) return event;
  if (type == kCGEventKeyDown) {
    if (gSwallowedKeys & bit) return NULL;  // auto-repeat of a key the review took
    if (reviewClaimsKey(event, code, liveNow())) { gSwallowedKeys |= bit; return NULL; }
    return event;
  }
  if (type == kCGEventKeyUp && (gSwallowedKeys & bit)) {
    gSwallowedKeys &= ~bit;
    if (!gSwallowedKeys && atomic_load(&gReviewState) == 0 && gReviewTap) CGEventTapEnable(gReviewTap, false);
    return NULL;
  }
  return event;
}

static void reviewTapEnable(BOOL on) {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!gReviewTap) return;
    if (on) CGEventTapEnable(gReviewTap, true);
    else if (!gSwallowedKeys) CGEventTapEnable(gReviewTap, false);
  });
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
      if (code == 53) {
        if (now - gLastEscape < 1.0) {
          gLastEscape = 0;
          inkCursorHideForUser();
          atomic_fetch_add(&gGeneration, 1);
          dispatch_async(gInputQueue, ^{ liveReleaseAll(); });
          liveEmit(@{ @"ev": @"escape2", @"t": @(now) });
          return event;
        }
        gLastEscape = now;
      }
      userActivity(@"key");
      break;
    }
    case kCGEventFlagsChanged:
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
      if (now - gUserMoveStart > 0.3) { gUserMoveStart = now; gUserMoveAccum = 0; }
      gUserMoveAccum += fabs(dx) + fabs(dy);
      // A resting hand jitters a point or two; a deliberate move does not.
      if (gUserMoveAccum >= 6) { gUserMoveAccum = 0; userActivity(@"mouse"); }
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
    CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp), reviewTapCallback, NULL);
  if (gReviewTap) {
    CFRunLoopSourceRef reviewSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, gReviewTap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), reviewSource, kCFRunLoopCommonModes);
    CFRelease(reviewSource);
    CGEventTapEnable(gReviewTap, false);
  }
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
@property(nonatomic) int debugExtra;
@property(nonatomic, readonly) dispatch_queue_t framesQueue;
- (void)startWithContent:(SCShareableContent *)content;
- (void)slotDidSample:(GlideDisplaySlot *)slot at:(double)now;
- (void)slotStopped:(GlideDisplaySlot *)slot error:(NSError *)error;
- (void)focus:(CGDirectDisplayID)displayID reply:(id)requestId;
- (void)refreshDisplays;
- (void)stopAllWithin:(double)seconds;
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
  if (type != SCStreamOutputTypeScreen || !CMSampleBufferIsValid(sampleBuffer)) return;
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

@implementation GlideLiveCapture {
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
  NSString *path = [self.directory stringByAppendingPathComponent:[NSString stringWithFormat:@"frame-%llu.jpg", seq % 4]];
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

- (void)stopAllWithin:(double)seconds {
  __block NSMutableArray<SCStream *> *streams = [NSMutableArray array];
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

// ---------------------------------------------------------------- ink overlay
//
// One borderless, transparent, click-through window per display, above
// everything, with sharingType none (and its app excluded from the capture
// filter) so the model never sees what is drawn. Main thread only. Layer
// coordinates are the window's own (origin bottom-left); global desktop
// points (origin top-left) are converted per display.

typedef struct { double r, g, b, a; } InkRGBA;

static const InkRGBA kInkDefault = { 1.0, 0.176, 0.42, 1.0 };     // #ff2d6b
static const InkRGBA kCursorDefault = { 0.486, 0.361, 1.0, 1.0 }; // #7c5cff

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
      @"violet": @"#7c5cff", @"accent": @"#ff2d6b", @"pink": @"#ff2d55", @"magenta": @"#ff00ff", @"brown": @"#a2845e",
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
@property(nonatomic, strong) CALayer *review;
@property(nonatomic, strong) CAShapeLayer *cursor;
@end
@implementation GlideOverlay
@end

static NSMutableDictionary<NSNumber *, GlideOverlay *> *gOverlays;
static NSMutableDictionary<NSString *, NSDictionary *> *gInkSpecs;
static NSMutableArray<NSString *> *gInkOrder;
static NSMutableDictionary<NSString *, NSArray<CALayer *> *> *gInkLayers;
static unsigned long gInkAuto = 0;
static atomic_bool gCursorEnabled = false;
static atomic_bool gCursorMovePending = false;
static _Atomic(double) gCursorX = 0;
static _Atomic(double) gCursorY = 0;
static InkRGBA gCursorColor = { 0.486, 0.361, 1.0, 1.0 };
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

static CAShapeLayer *inkMakeCursorLayer(void) {
  static const double outline[][2] = { {0, 0}, {0, 17}, {4.4, 13.2}, {7.3, 19.6}, {9.9, 18.4}, {7.1, 12.2}, {12.4, 12.2} };
  const double size = 1.25, pad = 3;
  double width = 12.4 * size + 2 * pad, height = 19.6 * size + 2 * pad;
  CGMutablePathRef path = CGPathCreateMutable();
  for (size_t index = 0; index < sizeof(outline) / sizeof(outline[0]); index += 1) {
    double x = pad + outline[index][0] * size, y = height - (pad + outline[index][1] * size);
    if (index == 0) CGPathMoveToPoint(path, NULL, x, y); else CGPathAddLineToPoint(path, NULL, x, y);
  }
  CGPathCloseSubpath(path);
  CAShapeLayer *layer = [CAShapeLayer layer];
  layer.bounds = CGRectMake(0, 0, width, height);
  layer.anchorPoint = CGPointMake(pad / width, (height - pad) / height); // the tip
  layer.path = path;
  CGPathRelease(path);
  layer.strokeColor = (__bridge CGColorRef)inkCG((InkRGBA){ 1, 1, 1, 1 }, 1);
  layer.lineWidth = 1.5;
  layer.lineJoin = kCALineJoinRound;
  layer.shadowColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0, 0, 0, 1 }, 1);
  layer.shadowOpacity = 0.4;
  layer.shadowRadius = 2;
  layer.shadowOffset = CGSizeMake(0, -1);
  layer.opacity = 0;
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
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
  CALayer *root = [CALayer layer];
  view.layer = root;      // layer-hosting: the layers below are ours
  view.wantsLayer = YES;
  window.contentView = view;
  overlay.window = window;
  overlay.root = root;
  overlay.ink = [CALayer layer];
  [root addSublayer:overlay.ink];
  overlay.cursor = inkMakeCursorLayer();
  overlay.cursor.fillColor = (__bridge CGColorRef)inkCG(gCursorColor, 1);
  [root addSublayer:overlay.cursor];
  return overlay;
}

static void inkPlaceOverlay(GlideOverlay *overlay, CGRect bounds, double primaryHeight) {
  overlay.bounds = bounds;
  overlay.scale = inkBackingScale(overlay.displayID, bounds);
  NSRect frame = NSMakeRect(bounds.origin.x, primaryHeight - bounds.origin.y - bounds.size.height, bounds.size.width, bounds.size.height);
  [overlay.window setFrame:frame display:NO];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  overlay.root.frame = CGRectMake(0, 0, bounds.size.width, bounds.size.height);
  overlay.ink.frame = overlay.root.bounds;
  overlay.root.contentsScale = overlay.scale;
  overlay.cursor.contentsScale = overlay.scale;
  [CATransaction commit];
  [overlay.window orderFrontRegardless];
}

static void inkForget(NSString *drawId) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (CALayer *layer in gInkLayers[drawId]) [layer removeFromSuperlayer];
  [CATransaction commit];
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

static void inkAnimateIn(CALayer *layer, BOOL stroke) {
  CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
  fade.fromValue = @0;
  fade.toValue = @1;
  fade.duration = stroke ? 0.1 : 0.18;
  [layer addAnimation:fade forKey:@"in"];
  if (stroke) {
    CABasicAnimation *draw = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
    draw.fromValue = @0;
    draw.toValue = @1;
    draw.duration = 0.18;
    draw.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [layer addAnimation:draw forKey:@"draw"];
  } else {
    CABasicAnimation *grow = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    grow.fromValue = @0.92;
    grow.toValue = @1;
    grow.duration = 0.18;
    grow.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [layer addAnimation:grow forKey:@"grow"];
  }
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
    NSFont *font = [NSFont systemFontOfSize:size weight:NSFontWeightSemibold];
    CGSize textSize = inkMeasure(text, font, 460);
    double padX = round(size * 0.7), padY = round(size * 0.4);
    double width = textSize.width + 2 * padX, height = textSize.height + 2 * padY;
    CGRect global = CGRectMake(x, y, width, height);
    for (GlideOverlay *overlay in gOverlays.allValues) {
      if (!CGRectIntersectsRect(global, overlay.bounds)) continue;
      CGPoint corner = inkLocal(overlay, x, y);
      CALayer *platter = [CALayer layer];
      platter.frame = CGRectMake(corner.x, corner.y - height, width, height);
      platter.backgroundColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0.07, 0.07, 0.09, 1 }, 0.84);
      platter.cornerRadius = fmin(10, height / 2);
      platter.borderColor = (__bridge CGColorRef)inkCG(color, 0.9);
      platter.borderWidth = 1.5;
      platter.shadowColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0, 0, 0, 1 }, 1);
      platter.shadowOpacity = 0.3;
      platter.shadowRadius = 4;
      platter.shadowOffset = CGSizeMake(0, -1);
      platter.contentsScale = overlay.scale;
      [platter addSublayer:inkTextLayer(text, font, (InkRGBA){ 1, 1, 1, 1 }, CGRectMake(padX, padY, textSize.width, textSize.height), overlay.scale)];
      if (animate) inkAnimateIn(platter, NO);
      [built addObject:@[ overlay, platter ]];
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
    for (NSUInteger index = 0; index < points.count; index += 1) {
      CGPoint point;
      if (!inkPoint(points[index], &point)) {
        CGPathRelease(path);
        *error = [NSString stringWithFormat:@"polyline point %lu is not [x,y].", (unsigned long)index];
        return nil;
      }
      if (index == 0) CGPathMoveToPoint(path, NULL, point.x, point.y); else CGPathAddLineToPoint(path, NULL, point.x, point.y);
    }
  } else {
    CGPathRelease(path);
    *error = @"Unknown shape. Use label, line, arrow, circle, rect or polyline.";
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
    layer.shadowColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0, 0, 0, 1 }, 1);
    layer.shadowOpacity = 0.35;
    layer.shadowRadius = 1.5;
    layer.shadowOffset = CGSizeMake(0, -0.5);
    layer.contentsScale = overlay.scale;
    if (animate) inkAnimateIn(layer, YES);
    [built addObject:@[ overlay, layer ]];
  }
  CGPathRelease(path);
  return built;
}

static void inkAttach(NSString *drawId, NSArray<NSArray *> *built) {
  NSMutableArray<CALayer *> *layers = [NSMutableArray array];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (NSArray *pair in built) {
    GlideOverlay *overlay = pair[0];
    CALayer *layer = pair[1];
    [overlay.ink addSublayer:layer];
    [layers addObject:layer];
  }
  [CATransaction commit];
  gInkLayers[drawId] = layers;
}

// Redraws every stored drawing (after the displays changed).
static void inkRebuildAll(void) {
  for (NSString *drawId in [gInkOrder copy]) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (CALayer *layer in gInkLayers[drawId]) [layer removeFromSuperlayer];
    [CATransaction commit];
    NSString *error = nil;
    NSArray *built = inkBuild(gInkSpecs[drawId], NO, &error);
    inkAttach(drawId, built ?: @[]);
  }
}

static void inkRemoveReviewLayers(void) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (GlideOverlay *overlay in gOverlays.allValues) {
    [overlay.review removeFromSuperlayer];
    overlay.review = nil;
  }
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
  NSArray *built = inkBuild(spec, YES, error);
  if (!built) return nil;
  inkForget(drawId);
  NSMutableDictionary *stored = [spec mutableCopy];
  stored[@"id"] = drawId;
  [stored removeObjectForKey:@"rid"];
  gInkSpecs[drawId] = stored;
  [gInkOrder addObject:drawId];
  inkAttach(drawId, built);
  while (gInkOrder.count > kInkMaxDrawings) inkForget(gInkOrder.firstObject);
  return @{ @"drawId": drawId, @"visible": @((BOOL)(built.count > 0)), @"drawings": @(gInkOrder.count) };
}

static NSDictionary *inkErase(id value) {
  NSString *drawId = inkIdString(value);
  NSUInteger erased = 0;
  if (drawId) {
    erased = gInkSpecs[drawId] ? 1 : 0;
    inkForget(drawId);
  } else {
    erased = gInkOrder.count;
    for (NSString *each in [gInkOrder copy]) inkForget(each);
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
    if (gCursorShown && liveNow() - atomic_load(&gLastAgentActionAt) < kCursorFadeAfter) return;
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
  if (!atomic_load(&gCursorEnabled)) return;
  atomic_store(&gCursorX, point.x);
  atomic_store(&gCursorY, point.y);
  if (press) {
    dispatch_async(dispatch_get_main_queue(), ^{ inkCursorApply(point, YES); });
    return;
  }
  if (atomic_exchange(&gCursorMovePending, true)) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    atomic_store(&gCursorMovePending, false);
    inkCursorApply(CGPointMake(atomic_load(&gCursorX), atomic_load(&gCursorY)), NO);
  });
}

static void inkShowReview(CGPoint point, double ms, NSString *label, unsigned long long token) {
  dispatch_async(dispatch_get_main_queue(), ^{
    inkEnsureOverlays();
    inkRemoveReviewLayers();
    gReviewShown = token;
    GlideOverlay *overlay = inkOverlayAt(point);
    if (!overlay) return;
    InkRGBA accent = gCursorColor;
    CGRect bounds = overlay.bounds;
    CGPoint center = inkLocal(overlay, point.x, point.y);
    CALayer *group = [CALayer layer];
    group.frame = overlay.root.bounds;
    const double radius = 15, box = 2 * radius + 8;
    CGPathRef circle = CGPathCreateWithEllipseInRect(CGRectMake(4, 4, 2 * radius, 2 * radius), NULL);
    CAShapeLayer *pulse = [CAShapeLayer layer];
    CAShapeLayer *ring = [CAShapeLayer layer];
    for (CAShapeLayer *layer in @[ pulse, ring ]) {
      layer.bounds = CGRectMake(0, 0, box, box);
      layer.position = center;
      layer.path = circle;
      layer.strokeColor = (__bridge CGColorRef)inkCG(accent, 1);
      layer.contentsScale = overlay.scale;
    }
    CGPathRelease(circle);
    ring.lineWidth = 3;
    ring.fillColor = (__bridge CGColorRef)inkCG(accent, 0.18);
    ring.shadowColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0, 0, 0, 1 }, 1);
    ring.shadowOpacity = 0.35;
    ring.shadowRadius = 2;
    pulse.lineWidth = 2.5;
    pulse.fillColor = NULL;
    CABasicAnimation *grow = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    grow.fromValue = @1;
    grow.toValue = @2.0;
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @0.9;
    fade.toValue = @0;
    CAAnimationGroup *beat = [CAAnimationGroup animation];
    beat.animations = @[ grow, fade ];
    beat.duration = 1.1;
    beat.repeatCount = HUGE_VALF;
    beat.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [pulse addAnimation:beat forKey:@"pulse"];
    pulse.opacity = 0;

    NSFont *labelFont = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
    NSFont *hintFont = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
    NSString *hint = @"Tab: go now  ·  Esc: stop";
    CGSize labelSize = inkMeasure(label, labelFont, 360);
    CGSize hintSize = inkMeasure(hint, hintFont, 360);
    const double padX = 12, padTop = 9, gap = 3, barGap = 8, barH = 3, padBottom = 9;
    double width = fmax(180, fmax(labelSize.width, hintSize.width) + 2 * padX);
    double height = padTop + labelSize.height + gap + hintSize.height + barGap + barH + padBottom;
    double gx = point.x + 24, gy = point.y + 20;
    if (gx + width > CGRectGetMaxX(bounds) - 8) gx = point.x - 24 - width;
    if (gy + height > CGRectGetMaxY(bounds) - 8) gy = point.y - 20 - height;
    gx = fmax(bounds.origin.x + 8, fmin(CGRectGetMaxX(bounds) - 8 - width, gx));
    gy = fmax(bounds.origin.y + 8, fmin(CGRectGetMaxY(bounds) - 8 - height, gy));
    CGPoint corner = inkLocal(overlay, gx, gy);
    CALayer *platter = [CALayer layer];
    platter.frame = CGRectMake(corner.x, corner.y - height, width, height);
    platter.backgroundColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0.07, 0.07, 0.09, 1 }, 0.88);
    platter.cornerRadius = 10;
    platter.borderColor = (__bridge CGColorRef)inkCG(accent, 0.9);
    platter.borderWidth = 1.5;
    platter.shadowColor = (__bridge CGColorRef)inkCG((InkRGBA){ 0, 0, 0, 1 }, 1);
    platter.shadowOpacity = 0.35;
    platter.shadowRadius = 6;
    platter.shadowOffset = CGSizeMake(0, -2);
    platter.contentsScale = overlay.scale;
    [platter addSublayer:inkTextLayer(label, labelFont, (InkRGBA){ 1, 1, 1, 1 },
      CGRectMake(padX, height - padTop - labelSize.height, labelSize.width, labelSize.height), overlay.scale)];
    [platter addSublayer:inkTextLayer(hint, hintFont, (InkRGBA){ 1, 1, 1, 0.72 },
      CGRectMake(padX, height - padTop - labelSize.height - gap - hintSize.height, hintSize.width, hintSize.height), overlay.scale)];
    CALayer *track = [CALayer layer];
    track.frame = CGRectMake(padX, padBottom, width - 2 * padX, barH);
    track.backgroundColor = (__bridge CGColorRef)inkCG((InkRGBA){ 1, 1, 1, 1 }, 0.16);
    track.cornerRadius = barH / 2;
    [platter addSublayer:track];
    CALayer *bar = [CALayer layer];
    bar.anchorPoint = CGPointMake(0, 0.5);
    bar.bounds = CGRectMake(0, 0, width - 2 * padX, barH);
    bar.position = CGPointMake(padX, padBottom + barH / 2);
    bar.backgroundColor = (__bridge CGColorRef)inkCG(accent, 1);
    bar.cornerRadius = barH / 2;
    CABasicAnimation *countdown = [CABasicAnimation animationWithKeyPath:@"transform.scale.x"];
    countdown.fromValue = @1;
    countdown.toValue = @0.001;
    countdown.duration = ms / 1000.0;
    countdown.fillMode = kCAFillModeForwards;
    countdown.removedOnCompletion = NO;
    [bar addAnimation:countdown forKey:@"countdown"];
    [platter addSublayer:bar];

    [group addSublayer:pulse];
    [group addSublayer:ring];
    [group addSublayer:platter];
    CABasicAnimation *appear = [CABasicAnimation animationWithKeyPath:@"opacity"];
    appear.fromValue = @0;
    appear.toValue = @1;
    appear.duration = 0.15;
    [group addAnimation:appear forKey:@"in"];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [overlay.root insertSublayer:group below:overlay.cursor];
    [CATransaction commit];
    overlay.review = group;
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
            @"reviewKeyTap": @((BOOL)(gReviewTap != NULL)) };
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
                      (__bridge NSString *)kAXPositionAttribute, (__bridge NSString *)kAXSizeAttribute ];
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
  if (error != kAXErrorSuccess || !hit) {
    if (hit) CFRelease(hit);
    BOOL timeout = error == kAXErrorCannotComplete;
    liveReply(requestId, NO, timeout ? @"ax_timeout" : @"ax_none",
      timeout ? @"The app under that point did not answer in time." : [NSString stringWithFormat:@"No accessibility element there (AX error %d).", (int)error], nil);
    return;
  }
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
  InkRGBA cursorColor = kCursorDefault;
  if (request[@"cursorColor"] && !inkParseColor(request[@"cursorColor"], &cursorColor)) cursorColor = kCursorDefault;
  gCursorColor = cursorColor;
  inkSyncOverlays();
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (GlideOverlay *overlay in gOverlays.allValues) overlay.cursor.fillColor = (__bridge CGColorRef)inkCG(gCursorColor, 1);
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

static int liveDeskRun(int argc, const char *argv[]) {
  (void)argc; (void)argv;
  gOutQueue = dispatch_queue_create("glide.live.out", DISPATCH_QUEUE_SERIAL);
  gInputQueue = dispatch_queue_create("glide.live.input", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
  gAXQueue = dispatch_queue_create("glide.live.ax", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_CONCURRENT, QOS_CLASS_USER_INITIATED, 0));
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
  CGDisplayRegisterReconfigurationCallback(displaysReconfigured, NULL);
  pthread_t reader;
  pthread_create(&reader, NULL, stdinReader, NULL);
  pthread_detach(reader);
  liveEmit(@{ @"ev": @"ready", @"pid": @(getpid()), @"accessibility": @(AXIsProcessTrusted()) });
  CFRunLoopRun();
  return 0;
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    return liveDeskRun(argc, argv);
  }
}
