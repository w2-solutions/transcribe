#import "TranscribeObjCGuard.h"

NSException * _Nullable TRCatchException(NS_NOESCAPE void (^block)(void)) {
    @try {
        block();
        return nil;
    } @catch (NSException *exception) {
        return exception;
    }
}
