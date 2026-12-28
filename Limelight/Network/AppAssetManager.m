//
//  AppManager.m
//  Moonlight
//
//  Created by Diego Waxemberg on 10/25/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "AppAssetManager.h"
#import "CryptoManager.h"
#import "Utils.h"
#import "HttpResponse.h"
#import "AppAssetRetriever.h"
#import "Moonlight-Swift.h"

@implementation AppAssetManager {
    NSOperationQueue* _opQueue;
    id<AppAssetCallback> _callback;
}

static const int MAX_REQUEST_COUNT = 4;

+ (NSString*) boxArtPathForApp:(TemporaryApp*)app {
    // Pythia: the caches folder is asked of the system once. Asking is a trip to the file
    // system, and the library asks for a cover's place for every game each time it builds its
    // list, which is several times each time it is drawn. In the system's report of the app
    // being stopped as it was left (2026-12-27), this line is where the main thread stood.
    static NSString *caches;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        caches = [[NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) objectAtIndex:0] copy];
    });
    NSString *filePath = caches;
    
    // Keep app assets separate by host UUID
    filePath = [filePath stringByAppendingPathComponent:app.host.uuid];
    
    // Use the app ID as the file name
    filePath = [filePath stringByAppendingPathComponent:app.id];
    
    // Add a png extension
    filePath = [filePath stringByAppendingPathExtension:@"png"];
    
    return filePath;
}

- (id) initWithCallback:(id<AppAssetCallback>)callback {
    self = [super init];
    _callback = callback;
    _opQueue = [[NSOperationQueue alloc] init];
    [_opQueue setMaxConcurrentOperationCount:MAX_REQUEST_COUNT];
    
    return self;
}

- (void) retrieveAssetsFromHost:(TemporaryHost*)host {
    for (TemporaryApp* app in host.appList) {
        if (![[NSFileManager defaultManager] fileExistsAtPath:[AppAssetManager boxArtPathForApp:app]]) {
            AppAssetRetriever* retriever = [[AppAssetRetriever alloc] init];
            retriever.app = app;
            retriever.host = host;
            retriever.callback = _callback;
            
            [_opQueue addOperation:retriever];
        }
    }
}

- (void) stopRetrieving {
    [_opQueue cancelAllOperations];
}

- (void) sendCallBackForApp:(TemporaryApp*)app {
    [_callback receivedAssetForApp:app];
}

@end
