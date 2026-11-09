#import "ObjCExceptionCatcher.h"

BOOL MFCatchObjCException(NS_NOESCAPE void (^block)(void), NSError **error) {
    @try {
        block();
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            NSMutableDictionary *info = [NSMutableDictionary dictionary];
            info[NSLocalizedDescriptionKey] = [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason ?: @"no reason"];
            info[@"ExceptionName"] = exception.name;
            if (exception.reason) info[@"ExceptionReason"] = exception.reason;
            *error = [NSError errorWithDomain:@"ObjCException" code:1 userInfo:info];
        }
        return NO;
    }
}
