// macOS 27 menu bar hiding for Tuck.
// Adapted from Hidden Bar (MIT License, Copyright (c) 2019 Dwarves Foundation).
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Whether macOS 27's private MenuBarClientCore framework, its classes and selectors resolve.
BOOL TuckNativeIsAvailable(void);

/// Keeps only these system items and apps visible; macOS hides every other status item.
/// Hiding lasts until TuckNativeInvalidate or until this process exits.
/// The completion runs on the main queue with the assertion to keep, or an error.
void TuckNativeActivate(NSArray<NSNumber *> *allowedSystemItems,
                        NSArray<NSString *> *allowedBundleIdentifiers,
                        void (^completion)(id _Nullable assertion, NSError * _Nullable error));

void TuckNativeInvalidate(id assertion);

NS_ASSUME_NONNULL_END
