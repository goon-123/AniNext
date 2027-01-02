#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Starts the engine for Cloudstream extensions inside the app and passes JSON texts to and from it.
/// The Java runtime it needs is loaded with the first request, never at the app's start, and stays until
/// the app ends: a process can have it only once.
@interface CloudstreamHost : NSObject

@property (class, readonly) CloudstreamHost *shared;
/// Whether this copy of the app has the engine in it.
@property (class, readonly) BOOL isBundled;
/// What the engine says on its own, on one of its threads.
@property (atomic, copy, nullable) void (^onEvent)(NSString *event);

/// The answer comes on one of the engine's threads, once for each request.
- (void)send:(NSString *)request folder:(NSString *)folder completion:(void (^)(NSString *answer))completion NS_SWIFT_DISABLE_ASYNC;

@end

NS_ASSUME_NONNULL_END
