#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface DaemonLauncher : NSObject
+ (BOOL)ensureCallMonitorRunning;
+ (void)reloadMonitorPreferencesWithAutoRecord:(BOOL)autoRecord;
@end

NS_ASSUME_NONNULL_END
