// Boopnook's line to the Mac's now-playing service.
//
// MediaRemote is private, and since macOS 15.4 it answers only Apple's own
// programs. Boopnook therefore loads this library into /usr/bin/perl, which is one,
// and talks to it over pipes. Apple can close this at any time; Boopnook then falls
// back to what public interfaces can tell it.
//
// Out, one JSON object a line: {"ready":true} once, then the current item or
// {"none":true} whenever it changes. In, one command a line: toggle, next,
// previous, seek <seconds>. The end of input ends the program.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <unistd.h>

typedef void (*RegisterFn)(dispatch_queue_t);
typedef void (*InfoFn)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef Boolean (*CommandFn)(int, CFDictionaryRef);
typedef void (*SeekFn)(double);

static InfoFn getInfo;
static CommandFn sendCommand;
static SeekFn setElapsed;
static NSString *lastSignature;
static NSString *lastArtwork;
static BOOL refreshIsDue;

static void say(NSDictionary *object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    if (!data) return;
    fwrite(data.bytes, 1, data.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static id value(NSDictionary *info, NSString *key) {
    return info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]];
}

/// A cover no bigger than it is ever drawn: some are thousands of pixels wide.
static NSData *thumbnail(NSData *picture) {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)picture, NULL);
    if (!source) return nil;
    NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                              (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
                              (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @192};
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) return nil;
    NSMutableData *jpeg = [NSMutableData data];
    CGImageDestinationRef out = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)jpeg,
                                                                 CFSTR("public.jpeg"), 1, NULL);
    if (out) {
        CGImageDestinationAddImage(out, image, NULL);
        if (!CGImageDestinationFinalize(out)) jpeg = nil;
        CFRelease(out);
    }
    CGImageRelease(image);
    return jpeg.length ? jpeg : nil;
}

static void report(NSDictionary *info) {
    Class request = NSClassFromString(@"MRNowPlayingRequest");
    id path = [request valueForKey:@"localNowPlayingPlayerPath"];
    NSString *title = value(info, @"Title");
    if (!path || ![title isKindOfClass:NSString.class] || title.length == 0) {
        if ([lastSignature isEqualToString:@"none"]) return;
        lastSignature = @"none";
        say(@{@"none": @YES});
        return;
    }
    NSString *app = [path valueForKeyPath:@"client.bundleIdentifier"] ?: @"";
    NSString *parent = [path valueForKeyPath:@"client.parentApplicationBundleIdentifier"] ?: @"";
    BOOL playing = ((BOOL (*)(Class, SEL))objc_msgSend)(request, sel_registerName("localIsPlaying"));

    NSString *artist = value(info, @"Artist") ?: @"";
    NSNumber *duration = value(info, @"Duration");
    NSNumber *elapsed = value(info, @"ElapsedTime");
    NSDate *stamp = value(info, @"Timestamp");
    double rate = [value(info, @"PlaybackRate") ?: @1 doubleValue];
    NSData *artwork = value(info, @"ArtworkData");
    NSString *artworkID = artwork.length
        ? [NSString stringWithFormat:@"%@|%@|%lu", title, artist, (unsigned long)artwork.length] : @"";

    // A position is news when it jumps, not as it ticks on: while playing, what
    // holds still is the moment the track would have started.
    double anchor = playing && stamp && rate > 0 ? stamp.timeIntervalSinceReferenceDate - elapsed.doubleValue / rate
                                                 : elapsed.doubleValue;
    NSString *signature = [NSString stringWithFormat:@"%@|%@|%d|%@|%@|%@|%lld|%@", app, parent, playing, title,
                           artist, duration, llround(anchor), artworkID];
    if ([signature isEqualToString:lastSignature]) return;
    lastSignature = signature;

    NSMutableDictionary *item = [@{@"app": parent.length ? parent : app, @"title": title, @"artist": artist,
                                   @"playing": @(playing)} mutableCopy];
    if (duration.doubleValue > 0 && isfinite(duration.doubleValue)) item[@"duration"] = duration;
    if (elapsed) {
        double position = elapsed.doubleValue;
        if (playing && stamp) position += MAX(0, -stamp.timeIntervalSinceNow) * rate;
        item[@"position"] = @(position);
    }
    if (artworkID.length) {
        item[@"artID"] = artworkID;
        // The picture is large, so it goes out once for each.
        if (![artworkID isEqualToString:lastArtwork]) {
            NSData *small = thumbnail(artwork);
            if (small) item[@"art"] = [small base64EncodedStringWithOptions:0];
            lastArtwork = artworkID;
        }
    }
    say(item);
}

static void refresh(void) {
    getInfo(dispatch_get_main_queue(), ^(CFDictionaryRef info) {
        report((__bridge NSDictionary *)info);
    });
}

/// Several notices come together; one look answers them all.
static void refreshSoon(void) {
    if (refreshIsDue) return;
    refreshIsDue = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        refreshIsDue = NO;
        refresh();
    });
}

static void obey(NSString *line) {
    if ([line isEqualToString:@"toggle"]) sendCommand(2, NULL);
    else if ([line isEqualToString:@"next"]) sendCommand(4, NULL);
    else if ([line isEqualToString:@"previous"]) sendCommand(5, NULL);
    else if ([line hasPrefix:@"seek "]) {
        double seconds = [line substringFromIndex:5].doubleValue;
        if (isfinite(seconds) && seconds >= 0) setElapsed(seconds);
    }
    refreshSoon();
}

__attribute__((visibility("default"))) void rim_media_run(void) {
    @autoreleasepool {
        void *service = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        RegisterFn listen = service ? (RegisterFn)dlsym(service, "MRMediaRemoteRegisterForNowPlayingNotifications") : NULL;
        getInfo = service ? (InfoFn)dlsym(service, "MRMediaRemoteGetNowPlayingInfo") : NULL;
        sendCommand = service ? (CommandFn)dlsym(service, "MRMediaRemoteSendCommand") : NULL;
        setElapsed = service ? (SeekFn)dlsym(service, "MRMediaRemoteSetElapsedTime") : NULL;
        if (!listen || !getInfo || !sendCommand || !setElapsed || !NSClassFromString(@"MRNowPlayingRequest")) exit(2);

        listen(dispatch_get_main_queue());
        for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                                 @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
                                 @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                                 @"kMRMediaRemoteNowPlayingPlaybackQueueChangedNotification"]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(NSNotification *note) { refreshSoon(); }];
        }

        dispatch_source_t input = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0,
                                                         dispatch_get_main_queue());
        NSMutableData *pending = [NSMutableData data];
        dispatch_source_set_event_handler(input, ^{
            char bytes[512];
            ssize_t count = read(STDIN_FILENO, bytes, sizeof bytes);
            if (count <= 0) exit(0);
            [pending appendBytes:bytes length:(NSUInteger)count];
            NSString *text = [[NSString alloc] initWithData:pending encoding:NSUTF8StringEncoding];
            NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
            if (lines.count < 2) return;
            for (NSUInteger i = 0; i + 1 < lines.count; i++) obey(lines[i]);
            [pending setData:[lines.lastObject dataUsingEncoding:NSUTF8StringEncoding]];
        });
        dispatch_resume(input);

        // In case a notice is missed.
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC, NSEC_PER_SEC);
        dispatch_source_set_event_handler(timer, ^{ refresh(); });
        say(@{@"ready": @YES});
        dispatch_resume(timer);
        CFRunLoopRun();
        exit(0);
    }
}
