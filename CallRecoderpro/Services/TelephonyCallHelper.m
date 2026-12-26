#import "TelephonyCallHelper.h"
#import <dlfcn.h>
#import <objc/message.h>

@implementation ActiveCallInfo
@end

@implementation TelephonyCallHelper

+ (nullable ActiveCallInfo *)currentActiveCall {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/TelephonyUtilities.framework/TelephonyUtilities", RTLD_LAZY);
    });

    Class callCenterClass = NSClassFromString(@"TUCallCenter");
    if (!callCenterClass) return nil;

    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    if (![callCenterClass respondsToSelector:sharedSel]) return nil;

    id center = ((id (*)(id, SEL))objc_msgSend)(callCenterClass, sharedSel);
    if (!center) return nil;

    SEL callsSel = NSSelectorFromString(@"currentAudioAndVideoCalls");
    if (![center respondsToSelector:callsSel]) return nil;

    NSArray *calls = ((id (*)(id, SEL))objc_msgSend)(center, callsSel);
    if (![calls isKindOfClass:[NSArray class]] || calls.count == 0) return nil;

    id call = calls.firstObject;
    ActiveCallInfo *info = [[ActiveCallInfo alloc] init];

    SEL handleSel = NSSelectorFromString(@"handle");
    if ([call respondsToSelector:handleSel]) {
        id handle = ((id (*)(id, SEL))objc_msgSend)(call, handleSel);
        SEL valueSel = NSSelectorFromString(@"value");
        if (handle && [handle respondsToSelector:valueSel]) {
            id val = ((id (*)(id, SEL))objc_msgSend)(handle, valueSel);
            if ([val isKindOfClass:[NSString class]]) {
                info.phoneNumber = (NSString *)val;
            }
        }
    }

    SEL providerSel = NSSelectorFromString(@"provider");
    if ([call respondsToSelector:providerSel]) {
        id provider = ((id (*)(id, SEL))objc_msgSend)(call, providerSel);
        SEL bundleSel = NSSelectorFromString(@"bundleIdentifier");
        if (provider && [provider respondsToSelector:bundleSel]) {
            id bid = ((id (*)(id, SEL))objc_msgSend)(provider, bundleSel);
            if ([bid isKindOfClass:[NSString class]]) {
                info.providerBundleId = (NSString *)bid;
            }
        }
    }

    SEL outgoingSel = NSSelectorFromString(@"isOutgoing");
    if ([call respondsToSelector:outgoingSel]) {
        info.isOutgoing = ((BOOL (*)(id, SEL))objc_msgSend)(call, outgoingSel);
    }

    return info;
}

@end
