#import <AVFoundation/AVFoundation.h>
#import "FlutterRTCAudioSink.h"
#import "RTCAudioSource+Private.h"
#include "media_stream_interface.h"
#include "audio_sink_bridge.h"
#include <limits>

@implementation FlutterRTCAudioSink {
    AudioSinkBridge *_bridge;
    webrtc::AudioSourceInterface* _audioSource;
}

- (instancetype) initWithAudioTrack:(RTCAudioTrack* )audio {
    self = [super init];
    rtc::scoped_refptr<webrtc::AudioSourceInterface> audioSourcePtr = audio.source.nativeAudioSource;
    _audioSource = audioSourcePtr.get();
    _bridge = new AudioSinkBridge((void*)CFBridgingRetain(self));
    _audioSource->AddSink(_bridge);
    return self;
}

- (void) close {
    _audioSource->RemoveSink(_bridge);
    delete _bridge;
    _bridge = nil;
    _audioSource = nil;
}

void RTCAudioSinkCallback (void *object, const void *audio_data, int bits_per_sample, int sample_rate, size_t number_of_channels, size_t number_of_frames)
{
    constexpr size_t maxAudioBufferSize = std::numeric_limits<UInt32>::max();
    if (bits_per_sample < 8 || number_of_channels == 0 || number_of_frames == 0) {
        return;
    }
    const auto bytesPerSample = static_cast<size_t>(bits_per_sample / 8);
    if (number_of_channels > maxAudioBufferSize / bytesPerSample) {
        return;
    }
    const auto bytesPerFrame = static_cast<UInt32>(bytesPerSample * number_of_channels);
    if (number_of_frames > maxAudioBufferSize / bytesPerFrame) {
        return;
    }
    const auto bufferSize = static_cast<UInt32>(bytesPerFrame * number_of_frames);
    const auto channels = static_cast<UInt32>(number_of_channels);

    AudioBufferList audioBufferList;
    AudioBuffer audioBuffer;
    audioBuffer.mData = (void*) audio_data;
    audioBuffer.mDataByteSize = bufferSize;
    audioBuffer.mNumberChannels = channels;
    audioBufferList.mNumberBuffers = 1;
    audioBufferList.mBuffers[0] = audioBuffer;
    AudioStreamBasicDescription audioDescription;
    audioDescription.mBytesPerFrame = bytesPerFrame;
    audioDescription.mBitsPerChannel = bits_per_sample;
    audioDescription.mBytesPerPacket = bytesPerFrame;
    audioDescription.mChannelsPerFrame = channels;
    audioDescription.mFormatID = kAudioFormatLinearPCM;
    audioDescription.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    audioDescription.mFramesPerPacket = 1;
    audioDescription.mReserved = 0;
    audioDescription.mSampleRate = sample_rate;
    CMAudioFormatDescriptionRef formatDesc;
    CMAudioFormatDescriptionCreate(kCFAllocatorDefault, &audioDescription, 0, nil, 0, nil, nil, &formatDesc);
    CMSampleBufferRef buffer;
    CMSampleTimingInfo timing;
    timing.decodeTimeStamp = kCMTimeInvalid;
    timing.presentationTimeStamp = CMTimeMake(0, sample_rate);
    timing.duration = CMTimeMake(1, sample_rate);
    CMSampleBufferCreate(kCFAllocatorDefault, nil, false, nil, nil, formatDesc, number_of_frames * number_of_channels, 1, &timing, 0, nil, &buffer);
    CMSampleBufferSetDataBufferFromAudioBufferList(buffer, kCFAllocatorDefault, kCFAllocatorDefault, 0, &audioBufferList);
    @autoreleasepool {
        FlutterRTCAudioSink* sink = (__bridge FlutterRTCAudioSink*)(object);
        sink.format = formatDesc;
        if (sink.bufferCallback != nil) {
            sink.bufferCallback(buffer);
        } else {
            NSLog(@"Buffer callback is nil");
        }
    }
}

@end
