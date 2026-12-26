#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface AudioTapRecorder : NSObject
@property (nonatomic, readonly) BOOL isRecording;
@property (nonatomic, readonly) NSTimeInterval currentTime;
@property (nonatomic, copy, nullable, readonly) NSString *lastError;

- (BOOL)startRecordingToURL:(NSURL *)url error:(NSError **)error;
- (void)stopRecording;
@end

NS_ASSUME_NONNULL_END
