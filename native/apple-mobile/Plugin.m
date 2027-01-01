#import "SurfaceApplePlugin.h"
#import <CoreLocation/CoreLocation.h>
#import <math.h>
#define SurfacePendingOperation SurfaceFenceOperation
#include "../apple-operation.h"

static NSString *const prefix = @"dev.surfacephp.fence.";
static NSString *const queueKey = @"dev.surfacephp.fence.events";

@interface SurfaceFences : NSObject <CLLocationManagerDelegate>
@property(nonatomic, strong) CLLocationManager *manager;
@property(nonatomic, strong) CLCircularRegion *pending;
@property(nonatomic, copy) SurfaceCompletion completion;
@end

static SurfaceFences *service;

@implementation SurfaceFences
+ (void)load {
    // Restore the delegate even when the system relaunches the app for a region event.
    @autoreleasepool {
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(launched:) name:UIApplicationDidFinishLaunchingNotification object:nil];
        [center addObserver:self selector:@selector(shutdown:) name:UIApplicationWillTerminateNotification object:nil];
    }
}

+ (void)launched:(NSNotification *)note {
    if (note.userInfo[UIApplicationLaunchOptionsLocationKey]) [self shared];
}

+ (void)shutdown:(NSNotification *)note {
    SurfaceFences *current = service;
    service = nil;
    current.manager.delegate = nil;
    if (current.pending) [current cancel:@"host_closed"];
    current.manager = nil;
}

+ (instancetype)shared {
    if (!service) {
        service = [SurfaceFences new];
        service.manager = [CLLocationManager new];
        service.manager.delegate = service;
    }
    return service;
}

- (void)record:(CLRegion *)region event:(NSString *)kind {
    if (![region.identifier hasPrefix:prefix]) return;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    NSMutableArray *events = [[store arrayForKey:queueKey] mutableCopy] ?: [NSMutableArray new];
    [events addObject:@{@"id":[region.identifier substringFromIndex:prefix.length], @"event":kind,
                        @"time":@(llround(NSDate.date.timeIntervalSince1970 * 1000))}];
    while (events.count > 100) [events removeObjectAtIndex:0];
    [store setObject:events forKey:queueKey];
}

- (void)locationManager:(CLLocationManager *)manager didEnterRegion:(CLRegion *)region {
    if (manager == self.manager) [self record:region event:@"enter"];
}
- (void)locationManager:(CLLocationManager *)manager didExitRegion:(CLRegion *)region {
    if (manager == self.manager) [self record:region event:@"exit"];
}
- (void)finish:(NSString *)error {
    SurfaceCompletion callback = self.completion;
    self.completion = nil;
    self.pending = nil;
    if (callback) callback(error ? nil : @YES, error);
}
- (void)cancel:(NSString *)error {
    CLCircularRegion *region = self.pending;
    self.pending = nil;
    @try { if (region) [self.manager stopMonitoringForRegion:region]; }
    @catch (NSException *exception) {}
    [self finish:error];
}
- (void)locationManager:(CLLocationManager *)manager didStartMonitoringForRegion:(CLRegion *)region {
    if (manager == self.manager && [region.identifier isEqualToString:self.pending.identifier]) [self finish:nil];
}
- (void)locationManager:(CLLocationManager *)manager monitoringDidFailForRegion:(CLRegion *)region withError:(NSError *)error {
    if (manager == self.manager && self.pending && (!region || [region.identifier isEqualToString:self.pending.identifier]))
        [self finish:@"monitoring_failed"];
}
@end

SURFACE_APPLE_PLUGIN(geofencing, ^(NSString *op, NSDictionary *args, SurfaceCompletion done) {
    SurfaceFences *fences = [SurfaceFences shared];
    CLLocationManager *manager = fences.manager;
    if ([op isEqualToString:@"drain"]) {
        NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
        NSArray *events = [store arrayForKey:queueKey] ?: @[];
        [store removeObjectForKey:queueKey];
        done(events, nil);
        return;
    }
    NSString *key = args[@"id"];
    if (![key isKindOfClass:NSString.class] || key.length > 64 ||
        [key rangeOfString:@"\\A[a-zA-Z0-9_-]{1,64}\\z" options:NSRegularExpressionSearch].location == NSNotFound) {
        done(nil, @"invalid_fence"); return;
    }
    NSString *identifier = [prefix stringByAppendingString:key];
    if (fences.pending) { done(nil, @"busy"); return; }
    if ([op isEqualToString:@"remove"]) {
        for (CLRegion *region in manager.monitoredRegions) {
            if ([region.identifier isEqualToString:identifier]) [manager stopMonitoringForRegion:region];
        }
        done(@YES, nil); return;
    }
    if (![op isEqualToString:@"add"]) { done(nil, @"invalid_fence"); return; }
    for (NSString *field in @[@"latitude", @"longitude", @"radius"]) {
        id number = args[field];
        if (![number isKindOfClass:NSNumber.class] || surfaceBoolean(number) || !isfinite([number doubleValue])) {
            done(nil, @"invalid_fence"); return;
        }
    }
    CLLocationCoordinate2D center = CLLocationCoordinate2DMake([args[@"latitude"] doubleValue], [args[@"longitude"] doubleValue]);
    double radius = [args[@"radius"] doubleValue];
    if (![CLLocationManager isMonitoringAvailableForClass:CLCircularRegion.class]) {
        done(nil, @"monitoring_unavailable"); return;
    }
    if (!CLLocationCoordinate2DIsValid(center) || trunc(radius) != radius || radius < 100 || radius > 100000 ||
        radius > manager.maximumRegionMonitoringDistance) { done(nil, @"invalid_fence"); return; }
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        done(nil, @"foreground_required"); return;
    }
    if (manager.authorizationStatus != kCLAuthorizationStatusAuthorizedAlways) {
        if (manager.authorizationStatus == kCLAuthorizationStatusNotDetermined ||
            manager.authorizationStatus == kCLAuthorizationStatusAuthorizedWhenInUse) {
            [manager requestAlwaysAuthorization];
        }
        done(nil, @"background_location_required"); return;
    }
    if (manager.accuracyAuthorization != CLAccuracyAuthorizationFullAccuracy) {
        done(nil, @"precise_location_required"); return;
    }
    CLCircularRegion *region = [[CLCircularRegion alloc] initWithCenter:center radius:radius identifier:identifier];
    // Core Location may return a copy of a region or an unqualified failure.
    // A new manager distinguishes retries even when the identifier is reused.
    CLLocationManager *attempt = [CLLocationManager new];
    if (!region || !attempt) { done(nil, @"monitoring_failed"); return; }
    manager.delegate = nil;
    fences.manager = attempt;
    attempt.delegate = fences;
    fences.pending = region;
    fences.completion = done;
    @try { [attempt startMonitoringForRegion:region]; }
    @catch (NSException *exception) {
        if (fences.pending == region) [fences cancel:@"monitoring_failed"];
        return;
    }
    __weak SurfaceFences *owner = fences;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (owner.pending == region) [owner cancel:@"monitoring_timeout"];
    });
})
