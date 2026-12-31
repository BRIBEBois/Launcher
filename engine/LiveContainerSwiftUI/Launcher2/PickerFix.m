// The same fix the engine has for the games it runs (TweakLoader/DocumentPicker.m), for the launcher itself.

#import "PickerFix.h"
#import "../../LiveContainer/FoundationPrivate.h"
#import "../../LiveContainer/LCSharedUtils.h"
#import <Security/Security.h>
#import <dlfcn.h>
#import <objc/runtime.h>

NSString *L2SignedAppID(void) {
    void *task = SecTaskCreateFromSelf(NULL);
    if (!task) return nil;
    id full = CFBridgingRelease(SecTaskCopyValueForEntitlement(task, CFSTR("application-identifier"), NULL));
    CFRelease(task);
    if (![full isKindOfClass:NSString.class]) return nil;
    NSRange dot = [full rangeOfString:@"."];
    return dot.location == NSNotFound ? full : [full substringFromIndex:dot.location + 1];
}

static void (*setHostOriginally)(id, SEL, NSString *);
static NSString *signedAs;

static void setHost(id configuration, SEL selector, NSString *given) {
    setHostOriginally(configuration, selector, signedAs);
}

BOOL L2FixFilePicker(void) {
    static BOOL inPlace = NO;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        signedAs = L2SignedAppID();
        if (!signedAs.length || [signedAs isEqualToString:NSBundle.mainBundle.bundleIdentifier]) { inPlace = YES; return; }
        if ([signedAs containsString:@"*"]) return;
        Class configuration = objc_getClass("DOCConfiguration");
        if (!configuration) {
            dlopen("/System/Library/PrivateFrameworks/DocumentManager.framework/DocumentManager", RTLD_LAZY);
            configuration = objc_getClass("DOCConfiguration");
        }
        Method method = configuration ? class_getInstanceMethod(configuration, sel_registerName("setHostIdentifier:")) : NULL;
        if (!method) return;
        setHostOriginally = (void (*)(id, SEL, NSString *))method_getImplementation(method);
        method_setImplementation(method, (IMP)setHost);
        inPlace = YES;
    });
    return inPlace;
}

BOOL L2SharesKeychain(void) {
    NSString *team = LCSharedUtils.teamIdentifier;
    if (!team.length) return NO;
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrAccount: @"NonExistentKey",
        (__bridge id)kSecAttrService: @"NonExistentService",
        (__bridge id)kSecAttrAccessGroup: [team stringByAppendingString:@".com.kdt.livecontainer.shared"],
        (__bridge id)kSecReturnData: @NO,
    };
    return SecItemCopyMatching((__bridge CFDictionaryRef)query, NULL) != errSecMissingEntitlement;
}
