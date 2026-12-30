#import <Foundation/Foundation.h>
#import <StoreKitTest/StoreKitTest.h>

// Compiled only by capture-tip-review-screenshot.sh for the iPhone Simulator.
// It activates Apple's local StoreKit test server; prices and product names
// still come through the app's normal Product.products(for:) request.
// This file is not part of the app target and makes no purchases.
static SKTestSession *BodVodScreenshotStoreKitSession;

__attribute__((constructor))
static void BodVodStartScreenshotStoreKitSession(void) {
    @autoreleasepool {
        const char *configurationPath = getenv("BODVOD_STOREKIT_CONFIG");
        if (configurationPath == NULL) { return; }
        NSError *error = nil;
        NSURL *url = [NSURL fileURLWithPath:@(configurationPath)];
        BodVodScreenshotStoreKitSession = [[SKTestSession alloc] initWithContentsOfURL:url error:&error];
        NSString *status = BodVodScreenshotStoreKitSession != nil
            ? @"StoreKit screenshot test session configured successfully. No purchases made."
            : [NSString stringWithFormat:@"StoreKit screenshot session failed: %@", error];
        NSLog(@"%@", status);
        [status writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:@"bodvod-storekit-screenshot-status.txt"]
                atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}
