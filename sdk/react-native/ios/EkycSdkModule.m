#import <React/RCTBridgeModule.h>

@interface RCT_EXTERN_MODULE(EkycSdk, NSObject)

RCT_EXTERN_METHOD(startVerification:(NSDictionary *)options
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject)

@end
