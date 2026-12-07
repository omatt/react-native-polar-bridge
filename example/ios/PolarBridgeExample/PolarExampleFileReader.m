#import <Foundation/Foundation.h>
#import <React/RCTBridgeModule.h>

@interface PolarExampleFileReader : NSObject <RCTBridgeModule>
@end

@implementation PolarExampleFileReader

RCT_EXPORT_MODULE()

+ (BOOL)requiresMainQueueSetup
{
  return NO;
}

RCT_EXPORT_METHOD(readBytes:(NSString *)path
                  length:(NSNumber *)length
                  offset:(NSNumber *)offset
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject)
{
  NSError *error = nil;
  NSFileHandle *file = [NSFileHandle fileHandleForReadingFromURL:[NSURL fileURLWithPath:path]
                                                          error:&error];
  if (file == nil) {
    reject(@"RECORDING_READ_FAILED", error.localizedDescription, error);
    return;
  }

  NSData *data = nil;
  if ([file seekToOffset:offset.unsignedLongLongValue error:&error]) {
    data = [file readDataUpToLength:length.unsignedIntegerValue error:&error];
  }
  [file closeAndReturnError:NULL];

  if (error != nil) {
    reject(@"RECORDING_READ_FAILED", error.localizedDescription, error);
    return;
  }

  // This encodes each byte as one JS character, matching RNFS's ASCII mode.
  resolve(data.length > 0 ? [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] : @"");
}

@end
