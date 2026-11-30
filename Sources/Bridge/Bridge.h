// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 LayoutKeeper contributors
#include <stdint.h>
#include <stddef.h>
#include <ApplicationServices/ApplicationServices.h>
// Runtime capability probe for cross-Space moves (no version table). Each field is 1 when present.
typedef struct {
    int skyLightLoaded, moveOperationClass, moveOperationABI, membershipRead, managedDisplaySpaces, mainConnection;
} SPCrossSpaceSymbols;
void SPProbeCrossSpaceSymbols(SPCrossSpaceSymbols * _Nonnull out);
// 1 when macOS >= 26 and every probed symbol resolves. Both dispatch entry points re-check this.
int SPControlledBridgeAvailable(void);
int SKMove(uint32_t windowID, uint64_t spaceID);
// Kernel process start time, in microseconds since the Unix epoch. Zero if unavailable.
uint64_t SKProcessStart(int32_t pid);
