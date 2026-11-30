// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 LayoutKeeper contributors
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import "Bridge.h"

// ABI first read from the 27.0/26A428 runtime; every call re-checks the method signatures at runtime. No hidden function addresses are used.
@interface NSObject (SpacePortObservedABI)
- (instancetype)initWithWindows:(NSArray *)windows spaceID:(uint64_t)spaceID;
- (void)performWithWMBridgeDelegate;
@end

static BOOL moveABIMatches(Class cls) {
    if (!cls) return NO;
    NSMethodSignature *init=[cls instanceMethodSignatureForSelector:@selector(initWithWindows:spaceID:)];
    NSMethodSignature *perform=[cls instanceMethodSignatureForSelector:@selector(performWithWMBridgeDelegate)];
    return init && init.numberOfArguments==4 && !strcmp(init.methodReturnType,"@") && !strcmp([init getArgumentTypeAtIndex:2],"@") && !strcmp([init getArgumentTypeAtIndex:3],"Q") && perform && perform.numberOfArguments==2 && !strcmp(perform.methodReturnType,"v");
}
void SPProbeCrossSpaceSymbols(SPCrossSpaceSymbols *out) {
    if (!out) return;
    memset(out,0,sizeof(*out));
    // Read-only: resolves symbols and inspects method signatures; nothing is called.
    void *library=dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight",RTLD_LAZY|RTLD_LOCAL);
    if (!library) return;
    out->skyLightLoaded=1;
    Class cls=NSClassFromString(@"SLSBridgedMoveWindowsToManagedSpaceOperation");
    out->moveOperationClass=cls!=nil;
    out->moveOperationABI=moveABIMatches(cls);
    out->membershipRead=dlsym(library,"SLSCopySpacesForWindows")!=NULL;
    out->managedDisplaySpaces=dlsym(library,"SLSCopyManagedDisplaySpaces")!=NULL;
    out->mainConnection=dlsym(library,"SLSMainConnectionID")!=NULL;
    dlclose(library);
}
int SPControlledBridgeAvailable(void) {
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion<26) return 0;
    SPCrossSpaceSymbols s;SPProbeCrossSpaceSymbols(&s);
    return s.skyLightLoaded && s.moveOperationClass && s.moveOperationABI && s.membershipRead && s.managedDisplaySpaces && s.mainConnection;
}

// Adapted for SpaceKeeper: callers validate window identity, type and route immediately before dispatch.
int SKMove(uint32_t windowID, uint64_t spaceID) {
    if (!windowID || !spaceID || ![NSThread isMainThread] || !AXIsProcessTrusted() || !SPControlledBridgeAvailable()) return 0;
    @try {
        Class cls = NSClassFromString(@"SLSBridgedMoveWindowsToManagedSpaceOperation");
        id operation = [[cls alloc] initWithWindows:@[@(windowID)] spaceID:spaceID];
        if (!operation) return 0;
        [operation performWithWMBridgeDelegate];
        return 1;
    } @catch (NSException *exception) {
        return 0;
    }
}

#import <libproc.h>
uint64_t SKProcessStart(int32_t pid) {
    struct proc_bsdinfo info = {0};
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info)) return 0;
    return info.pbi_start_tvsec * 1000000 + info.pbi_start_tvusec;
}
