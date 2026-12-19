#import "SurfaceApplePlugin.h"
#import <CoreLocation/CoreLocation.h>
#import <math.h>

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
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if (note.userInfo[UIApplicationLaunchOptionsLocationKey]) [SurfaceFences shared];
        }];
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
    [self record:region event:@"enter"];
}
- (void)locationManager:(CLLocationManager *)manager didExitRegion:(CLRegion *)region {
    [self record:region event:@"exit"];
}
- (void)finish:(NSString *)error {
    SurfaceCompletion callback = self.completion;
    self.completion = nil;
    self.pending = nil;
    if (callback) callback(error ? nil : @YES, error);
}
- (void)locationManager:(CLLocationManager *)manager didStartMonitoringForRegion:(CLRegion *)region {
    if ([region.identifier isEqualToString:self.pending.identifier]) [self finish:nil];
}
- (void)locationManager:(CLLocationManager *)manager monitoringDidFailForRegion:(CLRegion *)region withError:(NSError *)error {
    if (!region || [region.identifier isEqualToString:self.pending.identifier]) [self finish:@"monitoring_failed"];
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
    if (![op isEqualToString:@"add"] || ![args[@"latitude"] isKindOfClass:NSNumber.class] ||
        ![args[@"longitude"] isKindOfClass:NSNumber.class] || ![args[@"radius"] isKindOfClass:NSNumber.class]) {
        done(nil, @"invalid_fence"); return;
    }
    CLLocationCoordinate2D center = CLLocationCoordinate2DMake([args[@"latitude"] doubleValue], [args[@"longitude"] doubleValue]);
    double radius = [args[@"radius"] doubleValue];
    if (![CLLocationManager isMonitoringAvailableForClass:CLCircularRegion.class]) {
        done(nil, @"monitoring_unavailable"); return;
    }
    if (!CLLocationCoordinate2DIsValid(center) || !isfinite(radius) || radius < 100 || radius > 100000 ||
        radius > manager.maximumRegionMonitoringDistance) { done(nil, @"invalid_fence"); return; }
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
    fences.pending = region;
    fences.completion = done;
    [manager startMonitoringForRegion:region];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (fences.pending == region) {
            [manager stopMonitoringForRegion:region];
            [fences finish:@"monitoring_timeout"];
        }
    });
})
