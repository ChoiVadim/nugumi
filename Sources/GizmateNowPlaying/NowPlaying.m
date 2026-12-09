// The system's Now Playing for Gizmate. MediaRemote answers only Apple-signed processes
// since macOS 15.4, so this dylib is loaded by /usr/bin/perl (ungive/mediaremote-adapter's
// trick) and Gizmate reads the one JSON line it prints: MediaComponent.systemNowPlaying.
#import <Foundation/Foundation.h>
#include <dlfcn.h>

typedef void (*GetInfo)(dispatch_queue_t, void (^)(NSDictionary *));
typedef void (*GetPlaying)(dispatch_queue_t, void (^)(BOOL));
typedef void (*GetPID)(dispatch_queue_t, void (^)(int));

// Perl calls it as an XSUB, (pTHX_ CV *). It ignores both and leaves perl's stack alone.
__attribute__((visibility("default"))) void gizmate_now_playing(void *perl, void *cv) {
  @autoreleasepool {
    void *mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    GetInfo getInfo = (GetInfo)dlsym(mr, "MRMediaRemoteGetNowPlayingInfo");
    GetPlaying getPlaying = (GetPlaying)dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    GetPID getPID = (GetPID)dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationPID");
    if (!getInfo || !getPlaying || !getPID) { puts("error"); fflush(stdout); return; }

    dispatch_queue_t queue = dispatch_queue_create("gizmate.nowplaying", DISPATCH_QUEUE_SERIAL);
    dispatch_group_t group = dispatch_group_create();
    __block NSDictionary *info = nil;
    __block BOOL playing = NO;
    __block int pid = 0;
    dispatch_group_enter(group); getInfo(queue, ^(NSDictionary *d) { info = d; dispatch_group_leave(group); });
    dispatch_group_enter(group); getPlaying(queue, ^(BOOL p) { playing = p; dispatch_group_leave(group); });
    dispatch_group_enter(group); getPID(queue, ^(int p) { pid = p; dispatch_group_leave(group); });
    if (dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC))) { puts("error"); fflush(stdout); return; }
    if (!info.count) { puts("null"); fflush(stdout); return; }

    NSString *(^text)(NSString *) = ^(NSString *key) {
      id value = info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]];
      return [value isKindOfClass:NSString.class] ? value : @"";
    };
    double (^number)(NSString *) = ^(NSString *key) {
      return [info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]] doubleValue];
    };
    // ElapsedTime is as of Timestamp, and has moved on at PlaybackRate since.
    double position = number(@"ElapsedTime"), rate = number(@"PlaybackRate");
    NSDate *stamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
    if (playing && rate > 0 && [stamp isKindOfClass:NSDate.class]) position += -stamp.timeIntervalSinceNow * rate;

    NSMutableDictionary *out = [@{ @"pid": @(pid), @"title": text(@"Title"), @"artist": text(@"Artist"), @"album": text(@"Album"),
                                   @"duration": @(number(@"Duration")), @"position": @(MAX(position, 0)), @"playing": @(playing) } mutableCopy];
    NSData *art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
    if ([art isKindOfClass:NSData.class] && art.length) {
      NSString *mime = text(@"ArtworkMIMEType");
      out[@"artwork"] = [NSString stringWithFormat:@"data:%@;base64,%@", mime.length ? mime : @"image/jpeg", [art base64EncodedStringWithOptions:0]];
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:out options:0 error:nil];
    fwrite(json.bytes, 1, json.length, stdout);
    putchar('\n');
    fflush(stdout);
  }
}
