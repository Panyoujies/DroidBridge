//
//  PTPFallback.c
//  DroidBridge
//

#include "PTPFallback.h"

#include "../../Vendor/include/libusb-1.0/libusb.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static int is_ptp_interface(const struct libusb_interface_descriptor *setting) {
    return setting->bInterfaceClass == LIBUSB_CLASS_PTP
        && setting->bInterfaceSubClass == 0x01
        && setting->bInterfaceProtocol == 0x01
        && setting->bNumEndpoints >= 3;
}

static int device_has_ptp_interface(libusb_device *device,
                                    const struct libusb_device_descriptor *desc) {
    for (int configIndex = 0; configIndex < desc->bNumConfigurations; configIndex++) {
        struct libusb_config_descriptor *config = NULL;
        if (libusb_get_config_descriptor(device, (uint8_t)configIndex, &config) < 0) {
            continue;
        }

        int found = 0;
        for (uint8_t interfaceIndex = 0;
             interfaceIndex < config->bNumInterfaces && !found;
             interfaceIndex++) {
            const struct libusb_interface *interface = &config->interface[interfaceIndex];
            for (int altIndex = 0; altIndex < interface->num_altsetting; altIndex++) {
                if (is_ptp_interface(&interface->altsetting[altIndex])) {
                    found = 1;
                    break;
                }
            }
        }

        libusb_free_config_descriptor(config);
        if (found) { return 1; }
    }
    return 0;
}

int DBDDetectPTPDevices(LIBMTP_raw_device_t **outDevices, int *outCount) {
    if (outDevices == NULL || outCount == NULL) { return -1; }
    *outDevices = NULL;
    *outCount = 0;

    libusb_context *context = NULL;
    if (libusb_init(&context) < 0) { return -2; }

    libusb_device **usbDevices = NULL;
    ssize_t usbCount = libusb_get_device_list(context, &usbDevices);
    if (usbCount < 0) {
        libusb_exit(context);
        return -3;
    }

    LIBMTP_raw_device_t *result = NULL;
    int resultCount = 0;
    int capacity = 0;

    for (ssize_t i = 0; i < usbCount; i++) {
        struct libusb_device_descriptor desc;
        if (libusb_get_device_descriptor(usbDevices[i], &desc) < 0) { continue; }
        if (desc.bDeviceClass == LIBUSB_CLASS_HUB) { continue; }
        if (!device_has_ptp_interface(usbDevices[i], &desc)) { continue; }

        uint8_t bus = libusb_get_bus_number(usbDevices[i]);
        uint8_t address = libusb_get_device_address(usbDevices[i]);

        int duplicate = 0;
        for (int existing = 0; existing < resultCount; existing++) {
            if (result[existing].bus_location == bus
                && result[existing].devnum == address
                && result[existing].device_entry.vendor_id == desc.idVendor
                && result[existing].device_entry.product_id == desc.idProduct) {
                duplicate = 1;
                break;
            }
        }
        if (duplicate) { continue; }

        if (resultCount == capacity) {
            int newCapacity = capacity > 0 ? capacity * 2 : 4;
            LIBMTP_raw_device_t *grown = realloc(
                result,
                sizeof(LIBMTP_raw_device_t) * (size_t)newCapacity
            );
            if (grown == NULL) {
                free(result);
                libusb_free_device_list(usbDevices, 1);
                libusb_exit(context);
                return -4;
            }
            result = grown;
            capacity = newCapacity;
        }

        LIBMTP_raw_device_t *raw = &result[resultCount];
        memset(raw, 0, sizeof(*raw));
        raw->device_entry.vendor = NULL;
        raw->device_entry.vendor_id = desc.idVendor;
        raw->device_entry.product = NULL;
        raw->device_entry.product_id = desc.idProduct;
        raw->device_entry.device_flags = 0;
        raw->bus_location = bus;
        raw->devnum = address;
        resultCount++;
    }

    libusb_free_device_list(usbDevices, 1);
    libusb_exit(context);

    *outDevices = result;
    *outCount = resultCount;
    return 0;
}
