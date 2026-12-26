#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ActiveCallInfo : NSObject
@property (nonatomic, copy, nullable) NSString *phoneNumber;
@property (nonatomic, copy, nullable) NSString *providerBundleId;
@property (nonatomic, assign) BOOL isOutgoing;
@end

@interface TelephonyCallHelper : NSObject
+ (nullable ActiveCallInfo *)currentActiveCall;
@end

NS_ASSUME_NONNULL_END
