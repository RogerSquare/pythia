//
//  VideoDecoderRenderer.h
//  Moonlight
//
//  Created by Cameron Gutman on 10/18/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

@import AVFoundation;

#import "AnyVideoDecoderRenderer.h"

@interface VideoDecoderRenderer : NSObject <AnyVideoDecoderRenderer>
- (id)initWithView:(UIView*)view callbacks:(id<ConnectionCallbacks>)callbacks streamAspectRatio:(float)aspectRatio useFramePacing:(BOOL)useFramePacing;

- (void)setupWithVideoFormat:(int)videoFormat width:(int)videoWidth height:(int)videoHeight frameRate:(int)frameRate;
- (void)start;
- (void)stop;
- (void)setHdrMode:(BOOL)enabled;

/// Pythia: draw the picture through this renderer and not the view's own layer, for a surface
/// a layer cannot be (a curved one). Nil goes back to the layer. Main thread only. Whichever
/// takes over starts at a key frame, which is asked for here when a stream is running.
- (void)useSurfaceRenderer:(AVSampleBufferVideoRenderer*)renderer;

/// Pythia: why the surface renderer was given up for the view's layer, if it was: it refused a
/// frame. Nil otherwise. The picture carries on flat; whoever asked for the surface should know.
@property (nonatomic, readonly) NSString* surfaceRefusal;

/// Pythia: hands a frame to a renderer and returns nil, or returns why the renderer refused it.
/// A video renderer throws when it is given a frame before it has anywhere to show it; here
/// that is an answer and not the end of the app.
+ (NSString*)enqueue:(CMSampleBufferRef)sampleBuffer on:(AVSampleBufferVideoRenderer*)renderer;

- (int)submitDecodeBuffer:(unsigned char *)data length:(int)length bufferType:(int)bufferType decodeUnit:(PDECODE_UNIT)du;

@end
