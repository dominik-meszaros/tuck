// Adapted from Hidden Bar's HBNativeVisibilityShim (MIT License, Copyright (c) 2019 Dwarves Foundation).
// Objective-C so exceptions from a changed private API are caught instead of crashing Tuck.
#import "TuckNative.h"
#import <dlfcn.h>
#import <objc/message.h>

static NSString *const kFrameworkPath = @"/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore";
static NSString *const kConfigurationClass = @"MBAssessmentModeConfiguration";
static NSString *const kAssertionClass = @"MBAssessmentModeAssertion";

static SEL ConfigurationInit(void) { return NSSelectorFromString(@"initWithAllowedSystemItems:allowedBundleIdentifiers:"); }
static SEL Activate(void) { return NSSelectorFromString(@"activateWithConfiguration:completionHandler:"); }
static SEL Invalidate(void) { return NSSelectorFromString(@"invalidate"); }

static NSError *TuckNativeError(NSString *reason) {
    return [NSError errorWithDomain:@"TuckNative" code:1 userInfo:@{NSLocalizedDescriptionKey: reason}];
}

BOOL TuckNativeIsAvailable(void) {
    if (!dlopen(kFrameworkPath.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL)) return NO;
    Class configuration = NSClassFromString(kConfigurationClass);
    Class assertion = NSClassFromString(kAssertionClass);
    return configuration && assertion
        && [configuration instancesRespondToSelector:ConfigurationInit()]
        && [assertion instancesRespondToSelector:Activate()]
        && [assertion instancesRespondToSelector:Invalidate()];
}

void TuckNativeActivate(NSArray<NSNumber *> *allowedSystemItems,
                        NSArray<NSString *> *allowedBundleIdentifiers,
                        void (^completion)(id _Nullable assertion, NSError * _Nullable error)) {
    void (^finish)(id, NSError *) = ^(id assertion, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(assertion, error); });
    };
    if (!TuckNativeIsAvailable()) { finish(nil, TuckNativeError(@"MenuBarClientCore is unavailable")); return; }
    @try {
        // Both lists must be NSArrays: the framework indexes into them.
        id configuration = ((id (*)(id, SEL, NSArray *, NSArray *))objc_msgSend)(
            [NSClassFromString(kConfigurationClass) alloc], ConfigurationInit(),
            [allowedSystemItems copy], [allowedBundleIdentifiers copy]);
        id assertion = [[NSClassFromString(kAssertionClass) alloc] init];
        if (!configuration || !assertion) { finish(nil, TuckNativeError(@"Could not create the configuration")); return; }
        ((void (*)(id, SEL, id, void (^)(NSError *)))objc_msgSend)(assertion, Activate(), configuration, ^(NSError *error) {
            finish(error ? nil : assertion, error);
        });
    } @catch (NSException *exception) {
        finish(nil, TuckNativeError([NSString stringWithFormat:@"%@: %@", exception.name, exception.reason]));
    }
}

void TuckNativeInvalidate(id assertion) {
    @try {
        if ([assertion respondsToSelector:Invalidate()]) ((void (*)(id, SEL))objc_msgSend)(assertion, Invalidate());
    } @catch (NSException *exception) {
        NSLog(@"TuckNative: invalidate raised %@", exception.reason);
    }
}
