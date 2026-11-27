//
//  PTPFallback.h
//  DroidBridge
//
//  libmtp deliberately does not enumerate generic PTP cameras, but Android
//  phones in "Photo transfer" mode expose exactly that interface. Enumerate
//  them ourselves so libmtp's PTP session can open them.
//

#ifndef DroidBridge_PTPFallback_h
#define DroidBridge_PTPFallback_h

#include "../../Vendor/include/libmtp.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Returns 0 on success. On success `*outDevices` is a malloc'ed array of
/// `*outCount` raw devices (possibly zero), which the caller must free().
/// Vendor/product name pointers are NULL; libmtp only needs the IDs and bus
/// location and fills in the real metadata from the PTP session.
int DBDDetectPTPDevices(LIBMTP_raw_device_t **outDevices, int *outCount);

#ifdef __cplusplus
}
#endif

#endif /* DroidBridge_PTPFallback_h */
