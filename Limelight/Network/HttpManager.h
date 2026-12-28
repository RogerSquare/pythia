//
//  HttpManager.h
//  Moonlight
//
//  Created by Diego Waxemberg on 10/16/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "Foundation/Foundation.h"

@class HttpRequest;
@class HttpResponse;
@class StreamConfiguration;
@class TemporaryHost;

@interface HttpManager : NSObject <NSURLSessionDelegate>

- (id) initWithHost:(TemporaryHost*) host;
- (id) initWithAddress:(NSString*) hostAddressPortString httpsPort:(unsigned short) httpsPort serverCert:(NSData*) serverCert;
- (void) setServerCert:(NSData*) serverCert;
- (NSURLRequest*) newPairRequest:(NSData*)salt clientCert:(NSData*)clientCert;
- (NSURLRequest*) newUnpairRequest;
- (NSURLRequest*) newChallengeRequest:(NSData*)challenge;
- (NSURLRequest*) newChallengeRespRequest:(NSData*)challengeResp;
- (NSURLRequest*) newClientSecretRespRequest:(NSString*)clientPairSecret;
- (NSURLRequest*) newPairChallenge;
- (NSURLRequest*) newAppListRequest;
- (NSURLRequest*) newServerInfoRequest:(bool)fastFail;
- (NSURLRequest*) newHttpServerInfoRequest:(bool)fastFail;
- (NSURLRequest*) newHttpServerInfoRequest;
- (NSURLRequest*) newLaunchOrResumeRequest:(NSString*)verb config:(StreamConfiguration*)config;
- (NSURLRequest*) newQuitAppRequest;
// Pythia: this device's own host policy on an Apollo fork host. `changes` is extra query text
// such as @"&display=primary&mutedesk=1", or nil to only read it.
- (NSURLRequest*) newHostPolicyRequest:(NSString*)changes;
// Pythia: whether the game behind the running app is up yet, on an Apollo fork host.
- (NSURLRequest*) newGameStateRequest;
/// Pythia's Apollo only: the data rate of this device's running stream; with kbps above 0, asks for that rate.
- (NSURLRequest*) newBitrateRequest:(int)kbps;
/// Pythia's Apollo only: asks the PC to present a virtual Steam Controller for this device's stream.
- (NSURLRequest*) newSteamControllerRequest;
- (NSURLRequest*) newAppAssetRequestWithAppId:(NSString*)appId;
// Pythia: index 1 is a game's wide art and 2 its name as a picture, on a PC whose Apollo serves them
- (NSURLRequest*) newAppAssetRequestWithAppId:(NSString*)appId index:(int)index;
// Pythia: the owner's games that are not installed on the PC, and asking for one to be installed
- (NSURLRequest*) newLibraryRequest;
- (NSURLRequest*) newLibraryInstallRequest:(int)storeAppId;
// Pythia: VR on a PC with Pythia Host. `verb` is nil (where the session is), @"start", @"stop" or
// @"hands"; `query` is extra query text such as @"&appid=418650", or nil.
- (NSURLRequest*) newVRRequest:(NSString*)verb query:(NSString*)query;
// Pythia: the pictures a PC with Pythia Host offers as places to sit in, and one of them.
// `part` is @"picture" or @"card" (the small picture for lists).
- (NSURLRequest*) newPlacesRequest;
- (NSURLRequest*) newPlaceFileRequest:(NSString*)placeId part:(NSString*)part;
- (void) executeRequestSynchronously:(HttpRequest*)request;
// Pythia: the same for a large file. `arrived` is told ten times a second, on the caller's
// thread, how many bytes of the answer are here so far; when it returns NO the request is
// given up, and the response is left as one that failed.
- (void) executeRequestSynchronously:(HttpRequest*)request arrived:(BOOL (^)(int64_t bytes))arrived;

@end

