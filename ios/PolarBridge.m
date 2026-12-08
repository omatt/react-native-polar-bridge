#import <React/RCTBridgeModule.h>
#import <React/RCTEventEmitter.h>

@interface RCT_EXTERN_MODULE(PolarBridge, RCTEventEmitter)

RCT_EXTERN_METHOD(connectToDevice:(NSString *)deviceId
                 resolver:(RCTPromiseResolveBlock)resolve
                 rejecter:(RCTPromiseRejectBlock)reject)

RCT_EXTERN_METHOD(disconnectFromDevice:(NSString *)deviceId)
RCT_EXTERN_METHOD(enableSdkMode:(NSString *)deviceId)
RCT_EXTERN_METHOD(disableSdkMode:(NSString *)deviceId)
RCT_EXTERN_METHOD(scanDevices)
RCT_EXTERN_METHOD(fetchHrData:(NSString *)deviceId bufferMs:(nullable NSNumber *)bufferMs)
RCT_EXTERN_METHOD(disposeHrStream)
RCT_EXTERN_METHOD(fetchAccData:(NSString *)deviceId bufferMs:(nullable NSNumber *)bufferMs)
RCT_EXTERN_METHOD(disposeAccStream)
RCT_EXTERN_METHOD(fetchGyrData:(NSString *)deviceId bufferMs:(nullable NSNumber *)bufferMs)
RCT_EXTERN_METHOD(disposeGyrStream)
RCT_EXTERN_METHOD(fetchPpgData:(NSString *)deviceId bufferMs:(nullable NSNumber *)bufferMs)
RCT_EXTERN_METHOD(disposePpgStream)
RCT_EXTERN_METHOD(getBatteryLevel:(NSString *)deviceId
                 resolver:(RCTPromiseResolveBlock)resolve
                 rejecter:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(getChargerState:(NSString *)deviceId
                 resolver:(RCTPromiseResolveBlock)resolve
                 rejecter:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(setDeviceTime:(NSString *)deviceId)
RCT_EXTERN_METHOD(getDeviceTime:(NSString *)deviceId
                 resolver:(RCTPromiseResolveBlock)resolve
                 rejecter:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(getDiskSpace:(NSString *)deviceId
                 resolver:(RCTPromiseResolveBlock)resolve
                 rejecter:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(startOfflineRecording:(NSString *)deviceId
                 features:(NSArray *)features
                 resolver:(RCTPromiseResolveBlock)resolve
                 rejecter:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(stopOfflineRecording:(NSString *)deviceId
                 features:(NSArray *)features
                 resolver:(RCTPromiseResolveBlock)resolve
                 rejecter:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(getOfflineRecordingStatus:(NSString *)deviceId
                 resolve:(RCTPromiseResolveBlock)resolve
                 reject:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(setPolarRecordingTrigger:(NSString *)deviceId
                 recordingMode:(double)recordingMode
                 features:(NSArray *)features)
RCT_EXTERN_METHOD(fetchOfflineRecordings:(NSString *)deviceId
                 resolver:(RCTPromiseResolveBlock)resolve
                 rejecter:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(downloadOfflineRecording:(NSString *)deviceId
                 recordingPath:(NSString *)recordingPath
                 destinationPath:(nullable NSString *)destinationPath
                 resolver:(RCTPromiseResolveBlock)resolve
                 rejecter:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(downloadAllOfflineRecordings:(NSString *)deviceId
                 destinationPath:(nullable NSString *)destinationPath
                 resolver:(RCTPromiseResolveBlock)resolve
                 rejecter:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(deleteOfflineRecording:(NSString *)deviceId
                 recordingPath:(NSString *)recordingPath
                 resolve:(RCTPromiseResolveBlock)resolve
                 reject:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(deleteAllOfflineRecordings:(NSString *)deviceId)
RCT_EXTERN_METHOD(doFactoryReset:(NSString *)deviceId)

@end

@interface RCT_EXTERN_MODULE(PolarRecordingStorage, NSObject)
RCT_EXTERN_METHOD(begin:(NSString *)deviceId resolver:(RCTPromiseResolveBlock)resolve rejecter:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(end:(NSString *)sessionId resolver:(RCTPromiseResolveBlock)resolve rejecter:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(remove:(NSString *)sessionId resolver:(RCTPromiseResolveBlock)resolve rejecter:(RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(read:(NSString *)sessionId offset:(NSString *)offset limit:(NSNumber *)limit resolver:(RCTPromiseResolveBlock)resolve rejecter:(RCTPromiseRejectBlock)reject)
@end

// Call on the main thread during the host app's didFinishLaunching callback.
@interface PolarBluetoothRecovery : NSObject
+ (void)start;
@end

void PolarBridgeStartBluetoothRecovery(void)
{
  [PolarBluetoothRecovery start];
}
