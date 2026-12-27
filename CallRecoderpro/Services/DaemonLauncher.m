#import "DaemonLauncher.h"
#import <spawn.h>
#import <sys/sysctl.h>

extern char **environ;

@implementation DaemonLauncher

+ (BOOL)isProcessRunningNamed:(NSString *)name {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size == 0) {
        return NO;
    }
    struct kinfo_proc *procs = malloc(size);
    if (!procs) return NO;

    BOOL found = NO;
    if (sysctl(mib, 4, procs, &size, NULL, 0) == 0) {
        size_t count = size / sizeof(struct kinfo_proc);
        const char *target = [name UTF8String];
        for (size_t i = 0; i < count; i++) {
            if (strncmp(procs[i].kp_proc.p_comm, target, MAXCOMLEN) == 0) {
                found = YES;
                break;
            }
        }
    }
    free(procs);
    return found;
}

+ (void)reloadMonitorPreferencesWithAutoRecord:(BOOL)autoRecord {
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:@"wiki.qaq.trapp"];
    [defaults setBool:autoRecord forKey:@"RecordingAutomatically"];
    [defaults setBool:YES forKey:@"RecordingOnlyWhenConnected"];
    [defaults setBool:YES forKey:@"RecordingAutomaticallyEnhanced"];
    [defaults synchronize];

    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("wiki.qaq.trapp.notify.prefs-reload"),
        NULL,
        NULL,
        true
    );
}

+ (BOOL)ensureCallMonitorRunning {
    [self reloadMonitorPreferencesWithAutoRecord:YES];

    if ([self isProcessRunningNamed:@"call-monitor"]) {
        return YES;
    }

    NSString *monitorPath = [[NSBundle mainBundle].bundlePath stringByAppendingPathComponent:@"call-monitor"];
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:monitorPath]) {
        return NO;
    }

    const char *path = [monitorPath fileSystemRepresentation];
    char *const argv[] = { (char *)path, NULL };
    pid_t pid = 0;
    int status = posix_spawn(&pid, path, NULL, NULL, argv, environ);
    return (status == 0 && pid > 0);
}

@end
