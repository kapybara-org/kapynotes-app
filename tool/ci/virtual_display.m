// A 2x display for a GitHub Mac, which has only a small 1x one: macOS's own
// CGVirtualDisplay (no public header). It lasts as long as this process.
//
//   clang -fobjc-arc -framework Foundation -framework CoreGraphics \
//     virtual_display.m -o virtual-display && ./virtual-display 1680 1050 &
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width
                       height:(NSUInteger)height
                  refreshRate:(CGFloat)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(retain, nonatomic) NSArray *modes;
@end

@interface CGVirtualDisplayDescriptor : NSObject
@property(retain, nonatomic) dispatch_queue_t queue;
@property(retain, nonatomic) NSString *name;
@property(nonatomic) unsigned int maxPixelsWide;
@property(nonatomic) unsigned int maxPixelsHigh;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) unsigned int vendorID;
@property(nonatomic) unsigned int productID;
@property(nonatomic) unsigned int serialNum;
@end

@interface CGVirtualDisplay : NSObject
@property(readonly, nonatomic) unsigned int displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

int main(int argc, const char **argv) {
  @autoreleasepool {
    size_t width = argc > 2 ? strtoul(argv[1], NULL, 10) : 1680;
    size_t height = argc > 2 ? strtoul(argv[2], NULL, 10) : 1050;
    CGDirectDisplayID real = CGMainDisplayID();

    CGVirtualDisplayDescriptor *descriptor =
        [[NSClassFromString(@"CGVirtualDisplayDescriptor") alloc] init];
    descriptor.queue = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
    descriptor.name = @"Store shots";
    descriptor.vendorID = 0x1234;
    descriptor.productID = 0x5678;
    descriptor.serialNum = 1;
    descriptor.maxPixelsWide = (unsigned int)(2 * width);
    descriptor.maxPixelsHigh = (unsigned int)(2 * height);
    descriptor.sizeInMillimeters =
        CGSizeMake(2 * width * 25.4 / 220, 2 * height * 25.4 / 220);
    CGVirtualDisplay *display = [[NSClassFromString(@"CGVirtualDisplay") alloc]
        initWithDescriptor:descriptor];
    if (display == nil) {
      fprintf(stderr, "no virtual display\n");
      return 1;
    }

    // Both modes: with the larger one alone macOS offers only a big 1x screen.
    Class mode = NSClassFromString(@"CGVirtualDisplayMode");
    CGVirtualDisplaySettings *settings =
        [[NSClassFromString(@"CGVirtualDisplaySettings") alloc] init];
    settings.hiDPI = 1;
    settings.modes = @[
      [[mode alloc] initWithWidth:2 * width height:2 * height refreshRate:60],
      [[mode alloc] initWithWidth:width height:height refreshRate:60],
    ];
    if (![display applySettings:settings]) {
      fprintf(stderr, "the display refused its modes\n");
      return 1;
    }
    sleep(3);

    NSDictionary *all =
        @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes : @YES};
    NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(
        display.displayID, (__bridge CFDictionaryRef)all));
    CGDisplayModeRef retina = NULL;
    for (id each in modes) {
      CGDisplayModeRef m = (__bridge CGDisplayModeRef)each;
      if (CGDisplayModeGetWidth(m) == width &&
          CGDisplayModeGetPixelWidth(m) == 2 * width) {
        retina = m;
      }
    }
    if (retina == NULL) {
      fprintf(stderr, "no 2x mode among %lu\n", (unsigned long)modes.count);
      return 1;
    }
    // The main display is the one at the desktop's origin.
    CGDisplayConfigRef config;
    CGBeginDisplayConfiguration(&config);
    CGConfigureDisplayWithDisplayMode(config, display.displayID, retina, NULL);
    CGConfigureDisplayOrigin(config, display.displayID, 0, 0);
    CGConfigureDisplayOrigin(config, real, (int32_t)width, 0);
    CGError error =
        CGCompleteDisplayConfiguration(config, kCGConfigureForSession);
    if (error != kCGErrorSuccess) {
      fprintf(stderr, "could not arrange the displays: %d\n", error);
      return 1;
    }
    printf("virtual display %u, %zu x %zu at 2x\n", display.displayID, width,
           height);
    fflush(stdout);
    [[NSRunLoop currentRunLoop] run];
  }
  return 0;
}
