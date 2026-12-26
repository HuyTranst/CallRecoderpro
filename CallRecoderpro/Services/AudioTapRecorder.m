#import "AudioTapRecorder.h"
#import <AudioToolbox/AudioToolbox.h>
#import <AVFAudio/AVFAudio.h>
#import <objc/message.h>

#define kNumberBuffers 3
static const AudioQueuePropertyID kAQPropertyTap = 'qtap';

@interface AudioTapRecorder () {
    AudioQueueRef _queue;
    AudioQueueBufferRef _buffers[kNumberBuffers];
    ExtAudioFileRef _extAudioFile;
    AudioStreamBasicDescription _format;
    id _audioTap;
    NSDate *_startDate;
}
@property (nonatomic, readwrite) BOOL isRecording;
@property (nonatomic, copy, nullable, readwrite) NSString *lastError;
- (void)writeAudioBuffer:(AudioQueueBufferRef)inBuffer;
@end

static void AudioTapInputCallback(
    void *inUserData,
    AudioQueueRef inAQ,
    AudioQueueBufferRef inBuffer,
    const AudioTimeStamp *inStartTime,
    UInt32 inNumberPacketDescriptions,
    const AudioStreamPacketDescription *inPacketDescs
) {
    AudioTapRecorder *recorder = (__bridge AudioTapRecorder *)inUserData;
    if (!recorder.isRecording) return;

    [recorder writeAudioBuffer:inBuffer];

    if (recorder.isRecording) {
        AudioQueueEnqueueBuffer(inAQ, inBuffer, 0, NULL);
    }
}

typedef id (*InitTapDescFn)(id, SEL, id, id) __attribute__((ns_returns_retained));
typedef id (*InitTapFn)(id, SEL, id) __attribute__((ns_returns_retained));

@implementation AudioTapRecorder

- (void)writeAudioBuffer:(AudioQueueBufferRef)inBuffer {
    if (!_isRecording || _extAudioFile == NULL || inBuffer->mAudioDataByteSize == 0) return;
    AudioBufferList abl;
    abl.mNumberBuffers = 1;
    abl.mBuffers[0].mNumberChannels = 1;
    abl.mBuffers[0].mDataByteSize = inBuffer->mAudioDataByteSize;
    abl.mBuffers[0].mData = inBuffer->mAudioData;

    UInt32 frames = inBuffer->mAudioDataByteSize / sizeof(SInt16);
    if (frames > 0) {
        ExtAudioFileWrite(_extAudioFile, frames, &abl);
    }
}

- (NSTimeInterval)currentTime {
    if (!_startDate) return 0;
    return [[NSDate date] timeIntervalSinceDate:_startDate];
}

- (BOOL)startRecordingToURL:(NSURL *)url error:(NSError **)error {
    if (_isRecording) return YES;
    _lastError = nil;

    Class tapDescClass = NSClassFromString(@"ATAudioTapDescription");
    Class tapClass = NSClassFromString(@"ATAudioTap");
    if (!tapDescClass || !tapClass) {
        _lastError = @"ATAudioTap không khả dụng trên hệ thống này.";
        if (error) {
            *error = [NSError errorWithDomain:@"AudioTapRecorder" code:1 userInfo:@{NSLocalizedDescriptionKey: _lastError}];
        }
        return NO;
    }

    AVAudioFormat *avFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatInt16
                                                             sampleRate:44100.0
                                                               channels:1
                                                            interleaved:YES];
    _format = *(avFormat.streamDescription);

    // Tạo ATAudioTapDescription cho SystemWide/Telephony tap
    id tapDesc = [tapDescClass alloc];
    SEL tapInitSel = NSSelectorFromString(@"initTapInternalWithFormat:PIDs:");
    if ([tapDesc respondsToSelector:tapInitSel]) {
        tapDesc = ((InitTapDescFn)objc_msgSend)(tapDesc, tapInitSel, avFormat, @[]);
    } else {
        tapDesc = nil;
    }

    if (!tapDesc) {
        _lastError = @"Không khởi tạo được ATAudioTapDescription.";
        if (error) {
            *error = [NSError errorWithDomain:@"AudioTapRecorder" code:2 userInfo:@{NSLocalizedDescriptionKey: _lastError}];
        }
        return NO;
    }

    id tap = [tapClass alloc];
    SEL initWithDescSel = NSSelectorFromString(@"initWithTapDescription:");
    if ([tap respondsToSelector:initWithDescSel]) {
        tap = ((InitTapFn)objc_msgSend)(tap, initWithDescSel, tapDesc);
    } else {
        tap = nil;
    }

    if (!tap) {
        _lastError = @"Không khởi tạo được ATAudioTap (thiếu quyền TrollStore SystemWideTap).";
        if (error) {
            *error = [NSError errorWithDomain:@"AudioTapRecorder" code:3 userInfo:@{NSLocalizedDescriptionKey: _lastError}];
        }
        return NO;
    }
    _audioTap = tap;

    // Tạo file M4A đầu ra bằng ExtAudioFile
    AudioStreamBasicDescription dstFormat = {0};
    dstFormat.mSampleRate = 44100.0;
    dstFormat.mFormatID = kAudioFormatMPEG4AAC;
    dstFormat.mChannelsPerFrame = 1;

    OSStatus status = ExtAudioFileCreateWithURL((__bridge CFURLRef)url,
                                                kAudioFileM4AType,
                                                &dstFormat,
                                                NULL,
                                                kAudioFileFlags_EraseFile,
                                                &_extAudioFile);
    if (status != noErr) {
        _lastError = [NSString stringWithFormat:@"ExtAudioFileCreateWithURL lỗi: %d", (int)status];
        [self cleanup];
        if (error) {
            *error = [NSError errorWithDomain:@"AudioTapRecorder" code:status userInfo:@{NSLocalizedDescriptionKey: _lastError}];
        }
        return NO;
    }

    status = ExtAudioFileSetProperty(_extAudioFile,
                                     kExtAudioFileProperty_ClientDataFormat,
                                     sizeof(AudioStreamBasicDescription),
                                     &_format);
    if (status != noErr) {
        _lastError = [NSString stringWithFormat:@"ExtAudioFileSetProperty lỗi: %d", (int)status];
        [self cleanup];
        return NO;
    }

    status = AudioQueueNewInput(&_format,
                                AudioTapInputCallback,
                                (__bridge void *)self,
                                NULL,
                                kCFRunLoopCommonModes,
                                0,
                                &_queue);
    if (status != noErr) {
        _lastError = [NSString stringWithFormat:@"AudioQueueNewInput lỗi: %d", (int)status];
        [self cleanup];
        return NO;
    }

    CFTypeRef tapRef = (__bridge CFTypeRef)_audioTap;
    status = AudioQueueSetProperty(_queue, kAQPropertyTap, &tapRef, sizeof(tapRef));
    if (status != noErr) {
        _lastError = [NSString stringWithFormat:@"AudioQueueSetProperty(qtap) lỗi: %d", (int)status];
        [self cleanup];
        return NO;
    }

    UInt32 bufferSize = 4096 * sizeof(SInt16);
    for (int i = 0; i < kNumberBuffers; i++) {
        AudioQueueAllocateBuffer(_queue, bufferSize, &_buffers[i]);
        AudioQueueEnqueueBuffer(_queue, _buffers[i], 0, NULL);
    }

    _isRecording = YES;
    _startDate = [NSDate date];
    status = AudioQueueStart(_queue, NULL);
    if (status != noErr) {
        _lastError = [NSString stringWithFormat:@"AudioQueueStart lỗi: %d", (int)status];
        _isRecording = NO;
        [self cleanup];
        return NO;
    }

    return YES;
}

- (void)stopRecording {
    if (!_isRecording && !_queue && !_extAudioFile) return;
    _isRecording = NO;
    [self cleanup];
}

- (void)cleanup {
    if (_queue) {
        AudioQueueStop(_queue, true);
        AudioQueueDispose(_queue, true);
        _queue = NULL;
    }
    if (_extAudioFile) {
        ExtAudioFileDispose(_extAudioFile);
        _extAudioFile = NULL;
    }
    _audioTap = nil;
    _startDate = nil;
}

@end
