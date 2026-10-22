#import "CameraWebRTCFieldTrials.h"
#import <WebRTC/RTCFieldTrials.h>

void HomesteadRegisterCameraWebRTCFieldTrials(void) {
    // WebRTC 155's binary package exposes no factory-scoped field-trial API.
    // Keep NWPathMonitor enabled until the package exports that replacement.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    RTCInitFieldTrialDictionary(@{kRTCFieldTrialUseNWPathMonitor: kRTCFieldTrialEnabledValue});
#pragma clang diagnostic pop
}
