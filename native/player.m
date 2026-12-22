// player: the eyes and the hands of Glide's game player (src/player.js).
//
//   player MODEL.mlmodelc
//
// A program of its own that runs only while a game is played: it watches one
// display, reads every picture with a small trained network on the Neural
// Engine, and presses the keys it is told to. Nothing leaves the Mac, and
// nothing of this is loaded when no game is on.
//
// In, one JSON object per line:
//   {"op":"start","display":0,"exclude":[pid]}   0: the main display
//   {"op":"stage"}                               look again for where the game is
//   {"op":"key","name":"up","ms":45}             left, right, up, down or space
// The end of the input ends it; every key it holds is let go first.
//
// Out, packets: a 32-bit length, one letter, then
//   J  JSON: {"ev":"ready"}, {"ev":"stage","x":…}, {"ev":"error","error":…}
//   N  the time the picture was shown (double, seconds), then the numbers (floats)

#import <Accelerate/Accelerate.h>
#import <AppKit/AppKit.h>
#import <CoreML/CoreML.h>
#import <CoreMedia/CoreMedia.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <signal.h>
#include <stdatomic.h>

static const int64_t kSyntheticTag = 0x474C4944; // "GLID": livedesk knows these keys are not the user's
static const double kLongEdge = 1600;            // of the pictures it looks at
static const int kRate = 60;

static dispatch_queue_t gOut, gFrames, gKeys;

// ---------------------------------------------------------------- output

static void sendPacket(char kind, const void *one, size_t oneBytes, const void *two, size_t twoBytes) {
  NSMutableData *packet = [NSMutableData dataWithCapacity:5 + oneBytes + twoBytes];
  uint32_t length = (uint32_t)(1 + oneBytes + twoBytes);
  [packet appendBytes:&length length:4];
  [packet appendBytes:&kind length:1];
  if (oneBytes) [packet appendBytes:one length:oneBytes];
  if (twoBytes) [packet appendBytes:two length:twoBytes];
  dispatch_async(gOut, ^{ fwrite(packet.bytes, 1, packet.length, stdout); fflush(stdout); });
}

static void tell(NSDictionary *message) {
  NSData *data = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
  if (data) sendPacket('J', data.bytes, data.length, NULL, 0);
}

// ---------------------------------------------------------------- keys

static CGEventSourceRef gSource;
static bool gDown[128];                          // keys queue
static unsigned long long gPress[128];

static int codeFor(NSString *name) {
  NSDictionary *codes = @{ @"left": @123, @"right": @124, @"down": @125, @"up": @126, @"space": @49 };
  return codes[name] ? [codes[name] intValue] : -1;
}

static void post(int code, bool down) {
  CGEventRef event = CGEventCreateKeyboardEvent(gSource, (CGKeyCode)code, down);
  if (!event) return;
  CGEventSetFlags(event, kCGEventFlagMaskNonCoalesced | (code >= 123 && code <= 126 ? kCGEventFlagMaskNumericPad | kCGEventFlagMaskSecondaryFn : 0));
  CGEventSetIntegerValueField(event, kCGEventSourceUserData, kSyntheticTag);
  CGEventPost(kCGHIDEventTap, event);
  CFRelease(event);
  gDown[code] = down;
}

static void tapKey(NSString *name, double ms) {
  int code = codeFor(name);
  if (code < 0) return;
  dispatch_async(gKeys, ^{
    if (gDown[code]) post(code, false);
    post(code, true);
    unsigned long long press = ++gPress[code];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(fmax(20, fmin(500, ms)) * NSEC_PER_MSEC)), gKeys, ^{ if (gPress[code] == press && gDown[code]) post(code, false); });
  });
}

static void leave(int status) {
  dispatch_sync(gKeys, ^{ for (int code = 0; code < 128; code += 1) if (gDown[code]) post(code, false); });
  exit(status);
}

// ---------------------------------------------------------------- the trained sight

enum { kEyeW = 320, kEyeH = 208, kFarH = 160, kKept = 24 };
// The far end of the way once more, larger: this part of the picture's width
// (in its middle), from this part of its height down.
static const double kFarWide = 0.42, kFarTop = 0.15;
static const double kBack = 0.105;               // the network compares now with about this long ago

static MLModel *gModel;
static NSString *const gOutputs[2] = { @"lanes", @"me" };
static int gNumbers[2];
static MLMultiArray *gNearIn, *gFarIn;
static uint8_t *gNearSmall, *gFarSmall;          // BGRA
static float *gNearGrey[kKept], *gFarGrey[kKept], *gSaid;
static double gAt[kKept];
static int gNext;

static void forgetPictures(void) { for (int k = 0; k < kKept; k += 1) gAt[k] = -1e9; gNext = 0; }

static NSString *loadSight(NSString *path) {
  NSError *problem = nil;
  MLModelConfiguration *how = [[MLModelConfiguration alloc] init];
  // The graphics chip is busy drawing the game.
  if (@available(macOS 13.0, *)) how.computeUnits = MLComputeUnitsCPUAndNeuralEngine;
  gModel = [MLModel modelWithContentsOfURL:[NSURL fileURLWithPath:path] configuration:how error:&problem];
  if (!gModel) return problem.localizedDescription ?: @"The trained sight could not be loaded.";
  gNearIn = [[MLMultiArray alloc] initWithShape:@[@1, @4, @(kEyeH), @(kEyeW)] dataType:MLMultiArrayDataTypeFloat32 error:&problem];
  gFarIn = [[MLMultiArray alloc] initWithShape:@[@1, @4, @(kFarH), @(kEyeW)] dataType:MLMultiArrayDataTypeFloat32 error:&problem];
  if (!gNearIn || !gFarIn) return problem.localizedDescription ?: @"Out of memory.";
  int all = 1;
  for (int k = 0; k < 2; k += 1) {
    MLFeatureDescription *output = gModel.modelDescription.outputDescriptionsByName[gOutputs[k]];
    if (!output) return @"This is not the game player's sight.";
    gNumbers[k] = 1;
    for (NSNumber *side in output.multiArrayConstraint.shape) gNumbers[k] *= side.intValue;
    all += gNumbers[k];
  }
  gSaid = calloc((size_t)all, sizeof(float));
  gNearSmall = malloc(kEyeW * kEyeH * 4); gFarSmall = malloc(kEyeW * kFarH * 4);
  for (int k = 0; k < kKept; k += 1) { gNearGrey[k] = malloc(sizeof(float) * kEyeW * kEyeH); gFarGrey[k] = malloc(sizeof(float) * kEyeW * kFarH); }
  forgetPictures();
  return nil;
}

// Three colours of now and the grey of a moment ago, as the network takes them.
static void fill(MLMultiArray *in, const uint8_t *small, float *grey, const float *before, int count) {
  float *red = (float *)in.dataPointer, *green = red + count, *blue = red + 2 * count, *old = red + 3 * count;
  if (before == grey) memcpy(old, before, sizeof(float) * (size_t)count); // about to be written over
  for (int k = 0; k < count; k += 1) {
    float b = small[k * 4] / 255.f, g = small[k * 4 + 1] / 255.f, r = small[k * 4 + 2] / 255.f;
    red[k] = r; green[k] = g; blue[k] = b; grey[k] = 0.299f * r + 0.587f * g + 0.114f * b;
  }
  if (before != grey) memcpy(old, before ?: grey, sizeof(float) * (size_t)count);
}

// In plain order: the Neural Engine leaves gaps between the rows.
static void copyOut(MLMultiArray *list, float *out) {
  NSInteger sides = (NSInteger)list.shape.count, row = list.shape.lastObject.integerValue, rows = row ? list.count / row : 0, step = list.strides.lastObject.integerValue;
  const float *data = list.dataType == MLMultiArrayDataTypeFloat32 ? (const float *)list.dataPointer : NULL;
  for (NSInteger r = 0; r < rows; r += 1) {
    NSInteger left = r, from = 0;
    for (NSInteger side = sides - 2; side >= 0; side -= 1) { NSInteger size = list.shape[(NSUInteger)side].integerValue; from += (left % size) * list.strides[(NSUInteger)side].integerValue; left /= size; }
    for (NSInteger k = 0; k < row; k += 1) out[r * row + k] = data ? data[from + k * step] : list[(NSUInteger)(r * row + k)].floatValue;
  }
}

// One look at a part of a picture. How many numbers it gave, 0 for none.
static int look(const uint8_t *base, size_t width, size_t height, size_t stride, CGRect part, double shownAt) {
  part = CGRectIntersection(CGRectIntegral(part), CGRectMake(0, 0, width, height));
  if (part.size.width < 32 || part.size.height < 32) return 0;
  // The middle of the game's area in a fixed shape, as it was trained; a
  // narrower game gets black edges.
  double ratio = (double)kEyeW / kEyeH; int into = kEyeW;
  if (part.size.width / part.size.height > ratio) { double wide = part.size.height * ratio; part.origin.x += (part.size.width - wide) / 2; part.size.width = wide; }
  else into = MAX(16, (int)lround(kEyeH * part.size.width / part.size.height));
  memset(gNearSmall, 0, kEyeW * kEyeH * 4);
  vImage_Buffer from = { (void *)(base + (size_t)part.origin.y * stride + (size_t)part.origin.x * 4), (vImagePixelCount)part.size.height, (vImagePixelCount)part.size.width, stride };
  vImage_Buffer to = { gNearSmall + ((kEyeW - into) / 2) * 4, kEyeH, (vImagePixelCount)into, kEyeW * 4 };
  if (vImageScale_ARGB8888(&from, &to, NULL, kvImageNoFlags) != kvImageNoError) return 0;
  int earlier = -1; double nearest = 0.05;
  for (int k = 0; k < kKept; k += 1) { double off = fabs(shownAt - gAt[k] - kBack); if (off < nearest) { nearest = off; earlier = k; } }
  fill(gNearIn, gNearSmall, gNearGrey[gNext], earlier < 0 ? NULL : gNearGrey[earlier], kEyeW * kEyeH);

  double wide = part.size.width * kEyeW / into, tall = kFarH * wide * kFarWide / kEyeW;
  CGRect whole = CGRectMake(CGRectGetMidX(part) - wide * kFarWide / 2, part.origin.y + part.size.height * kFarTop, wide * kFarWide, tall);
  CGRect there = CGRectIntersection(whole, part); double scale = kEyeW / whole.size.width;
  memset(gFarSmall, 0, kEyeW * kFarH * 4);
  size_t x0 = (size_t)lround(there.origin.x), y0 = (size_t)lround(there.origin.y), x1 = (size_t)lround(CGRectGetMaxX(there)), y1 = (size_t)lround(CGRectGetMaxY(there));
  size_t left = (size_t)MAX(0, lround((there.origin.x - whole.origin.x) * scale)), across = MIN((size_t)kEyeW - left, (size_t)lround(there.size.width * scale)), down = MIN((size_t)kFarH, (size_t)lround(there.size.height * scale));
  if (x1 > x0 + 4 && y1 > y0 + 4 && across > 4 && down > 4) {
    vImage_Buffer close = { (void *)(base + y0 * stride + x0 * 4), y1 - y0, x1 - x0, stride }, large = { gFarSmall + left * 4, down, across, kEyeW * 4 };
    if (vImageScale_ARGB8888(&close, &large, NULL, kvImageNoFlags) != kvImageNoError) return 0;
  }
  fill(gFarIn, gFarSmall, gFarGrey[gNext], earlier < 0 ? NULL : gFarGrey[earlier], kEyeW * kFarH);

  gSaid[0] = earlier < 0 ? 0 : (float)(shownAt - gAt[earlier]);
  // One picture every 12 ms is enough to look back on.
  if (shownAt - gAt[(gNext + kKept - 1) % kKept] > 0.012) { gAt[gNext] = shownAt; gNext = (gNext + 1) % kKept; }
  NSError *problem = nil;
  MLDictionaryFeatureProvider *given = [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{ @"picture": gNearIn, @"far": gFarIn } error:&problem];
  id<MLFeatureProvider> said = given ? [gModel predictionFromFeatures:given error:&problem] : nil;
  int at = 1;
  for (int k = 0; k < 2; k += 1) {
    MLMultiArray *list = [said featureValueForName:gOutputs[k]].multiArrayValue;
    if (!list || list.count < gNumbers[k]) return 0;
    copyOut(list, gSaid + at);
    at += gNumbers[k];
  }
  return at;
}

// ---------------------------------------------------------------- where the game is

// The area that changes all the time while the game runs, looked at in cells
// of 16 pixels for about a second.
enum { kCell = 16, kStageLooks = 12 };
static struct { uint8_t *was; uint16_t *hits; size_t columns, rows; int looks; double at; bool found; CGRect box; } gStage;

static void stageAgain(void) { gStage.found = false; gStage.looks = -1; gStage.at = -1; forgetPictures(); }

static void findStage(const uint8_t *base, size_t width, size_t height, size_t stride, double now) {
  size_t columns = width / kCell, rows = height / kCell;
  if (columns != gStage.columns || rows != gStage.rows) {
    free(gStage.was); free(gStage.hits);
    gStage.was = calloc(columns * rows, 4); gStage.hits = calloc(columns * rows, sizeof(uint16_t));
    gStage.columns = columns; gStage.rows = rows; gStage.looks = -1;
  }
  if (gStage.looks >= 0 && now - gStage.at > 1) gStage.looks = -1; // a pause: begin again
  if (gStage.looks >= 0 && now - gStage.at < 0.055) return;
  if (gStage.looks < 0) memset(gStage.hits, 0, columns * rows * sizeof(uint16_t));
  gStage.at = now; gStage.looks += 1;
  for (size_t row = 0, cell = 0; row < rows; row += 1) for (size_t column = 0; column < columns; column += 1, cell += 1) {
    bool moved = false;
    for (size_t k = 0; k < 4; k += 1) {
      const uint8_t *px = base + (row * kCell + 3 + (k >> 1) * 8) * stride + (column * kCell + 3 + (k & 1) * 8) * 4;
      int luma = (px[2] * 2 + px[1] * 5 + px[0]) >> 3;
      if (abs(luma - gStage.was[cell * 4 + k]) > 7) moved = true;
      gStage.was[cell * 4 + k] = (uint8_t)luma;
    }
    if (gStage.looks > 0 && moved) gStage.hits[cell] += 1;
  }
  if (gStage.looks < kStageLooks) return;
  // Rows and columns where a good part of the cells keeps changing.
  int *across = calloc(columns, sizeof(int)), *down = calloc(rows, sizeof(int)), all = 0, most = 0, tallest = 0;
  for (size_t row = 0, cell = 0; row < rows; row += 1) for (size_t column = 0; column < columns; column += 1, cell += 1)
    if (gStage.hits[cell] >= gStage.looks * 0.3) { across[column] += 1; down[row] += 1; all += 1; }
  for (size_t row = 0; row < rows; row += 1) most = MAX(most, down[row]);
  for (size_t column = 0; column < columns; column += 1) tallest = MAX(tallest, across[column]);
  long left = (long)columns, right = -1, top = (long)rows, bottom = -1;
  for (long row = 0; row < (long)rows; row += 1) if (down[row] > most * 0.25) { top = MIN(top, row); bottom = MAX(bottom, row); }
  for (long column = 0; column < (long)columns; column += 1) if (across[column] > tallest * 0.25) { left = MIN(left, column); right = MAX(right, column); }
  free(across); free(down);
  gStage.looks = -1;
  if (all < 60 || right - left < 9 || bottom - top < 9) return;
  gStage.box = CGRectMake(left * kCell, top * kCell, MIN((double)width, (right + 1) * kCell) - left * kCell, MIN((double)height, (bottom + 1) * kCell) - top * kCell);
  gStage.found = true;
  tell(@{ @"ev": @"stage", @"x": @(gStage.box.origin.x), @"y": @(gStage.box.origin.y), @"w": @(gStage.box.size.width), @"h": @(gStage.box.size.height), @"of": @[@(width), @(height)] });
}

static void picture(const uint8_t *base, size_t width, size_t height, size_t stride, double shownAt) {
  if (!gStage.found) { findStage(base, width, height, stride, shownAt); return; }
  int count = look(base, width, height, stride, gStage.box, shownAt);
  if (count) sendPacket('N', &shownAt, sizeof shownAt, gSaid, (size_t)count * sizeof(float));
}

// ---------------------------------------------------------------- the screen

@interface GlidePlayerScreen : NSObject <SCStreamOutput, SCStreamDelegate>
@property (nonatomic, strong) SCStream *stream;
@end

@implementation GlidePlayerScreen
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
  if (type != SCStreamOutputTypeScreen || !CMSampleBufferIsValid(sample)) return;
  CVPixelBufferRef buffer = CMSampleBufferGetImageBuffer(sample); // nothing changed: no picture
  if (!buffer) return;
  double now = CACurrentMediaTime();
  CMTime shown = CMSampleBufferGetPresentationTimeStamp(sample);
  double at = CMTIME_IS_NUMERIC(shown) && fabs(CMTimeGetSeconds(shown) - now) < 1 ? CMTimeGetSeconds(shown) : now;
  @autoreleasepool {
    CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    const uint8_t *base = CVPixelBufferGetBaseAddress(buffer);
    if (base) picture(base, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), CVPixelBufferGetBytesPerRow(buffer), at);
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
  }
}
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error { tell(@{ @"ev": @"error", @"error": error.localizedDescription ?: @"The screen stream ended." }); }
@end

static GlidePlayerScreen *gScreen;

static void watch(CGDirectDisplayID wanted, NSArray *exclude) {
  [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES completionHandler:^(SCShareableContent *content, NSError *error) {
    SCDisplay *display = nil;
    for (SCDisplay *one in content.displays) if (one.displayID == (wanted ?: CGMainDisplayID())) display = one;
    if (!display) { tell(@{ @"ev": @"error", @"error": error.localizedDescription ?: @"There is no such display." }); return; }
    // Glide's own pointer and words move too, and are no part of the game.
    NSMutableArray *leftOut = [NSMutableArray array];
    for (SCRunningApplication *app in content.applications) if ([exclude containsObject:@(app.processID)]) [leftOut addObject:app];
    SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:display excludingApplications:leftOut exceptingWindows:@[]];
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display.displayID);
    double sharp = mode ? (double)CGDisplayModeGetPixelWidth(mode) / fmax(1, CGDisplayModeGetWidth(mode)) : 1;
    if (mode) CGDisplayModeRelease(mode);
    double wide = display.width * sharp, high = display.height * sharp, factor = fmin(1, kLongEdge / fmax(wide, high));
    SCStreamConfiguration *config = [[SCStreamConfiguration alloc] init];
    config.width = (size_t)(wide * factor) & ~(size_t)1; config.height = (size_t)(high * factor) & ~(size_t)1;
    config.minimumFrameInterval = CMTimeMake(1, kRate);
    config.pixelFormat = kCVPixelFormatType_32BGRA;
    config.colorSpaceName = kCGColorSpaceSRGB;
    config.showsCursor = NO;
    config.queueDepth = 3;
    gScreen = [[GlidePlayerScreen alloc] init];
    gScreen.stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:gScreen];
    NSError *problem = nil;
    [gScreen.stream addStreamOutput:gScreen type:SCStreamOutputTypeScreen sampleHandlerQueue:gFrames error:&problem];
    [gScreen.stream startCaptureWithCompletionHandler:^(NSError *failed) {
      if (failed || problem) tell(@{ @"ev": @"error", @"error": (failed ?: problem).localizedDescription ?: @"The screen could not be watched." });
      else tell(@{ @"ev": @"ready", @"w": @(config.width), @"h": @(config.height) });
    }];
  }];
}

static void handle(NSDictionary *message) {
  NSString *op = message[@"op"];
  if ([op isEqual:@"key"]) tapKey(message[@"name"], [message[@"ms"] doubleValue] ?: 45);
  else if ([op isEqual:@"stage"]) dispatch_async(gFrames, ^{ stageAgain(); });
  else if ([op isEqual:@"start"]) watch((CGDirectDisplayID)[message[@"display"] unsignedIntValue], [message[@"exclude"] isKindOfClass:[NSArray class]] ? message[@"exclude"] : @[]);
}

// For the tests: pictures over a pipe instead of the screen. One request is
// width and height (32-bit each), the time (double), then the BGRA pixels.
static int readPictures(void) {
  uint32_t size[2]; double at; uint8_t *pixels = NULL;
  while (fread(size, 4, 2, stdin) == 2 && fread(&at, 8, 1, stdin) == 1) {
    size_t bytes = (size_t)size[0] * size[1] * 4;
    if (!bytes || bytes > 1u << 28) return 2;
    pixels = realloc(pixels, bytes);
    if (fread(pixels, 1, bytes, stdin) != bytes) break;
    @autoreleasepool { picture(pixels, size[0], size[1], size[0] * 4, at); }
  }
  dispatch_sync(gOut, ^{});
  return 0;
}

int main(int argc, const char *argv[]) { @autoreleasepool {
  if (argc < 2) { fprintf(stderr, "player MODEL.mlmodelc\n"); return 2; }
  signal(SIGPIPE, SIG_IGN);
  gOut = dispatch_queue_create("glide.player.out", DISPATCH_QUEUE_SERIAL);
  gKeys = dispatch_queue_create("glide.player.keys", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
  gFrames = dispatch_queue_create("glide.player.frames", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
  gSource = CGEventSourceCreate(kCGEventSourceStatePrivate);
  gStage.looks = -1;
  NSString *wrong = loadSight(@(argv[1]));
  if (wrong) { tell(@{ @"ev": @"error", @"error": wrong }); dispatch_sync(gOut, ^{}); return 1; }
  if (argc > 2 && strcmp(argv[2], "pictures") == 0) return readPictures();
  [NSApplication sharedApplication];
  [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
  signal(SIGTERM, SIG_IGN);
  dispatch_source_t term = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
  dispatch_source_set_event_handler(term, ^{ leave(0); });
  dispatch_resume(term);
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
    char *line = NULL; size_t room = 0; ssize_t length;
    while ((length = getline(&line, &room, stdin)) > 0) @autoreleasepool {
      id message = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:line length:(NSUInteger)length] options:0 error:nil];
      if ([message isKindOfClass:[NSDictionary class]]) handle(message);
    }
    leave(0); // Glide let go
  });
  CFRunLoopRun();
  return 0;
} }
