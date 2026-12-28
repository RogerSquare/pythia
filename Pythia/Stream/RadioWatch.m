//
//  RadioWatch.m
//  Pythia
//

#import "RadioWatch.h"

#import <ifaddrs.h>
#import <net/if.h>
#import <net/if_var.h>
#import <string.h>
#import <sys/socket.h>

PythiaInterfaceReading PythiaReadInterface(const char *name) {
    PythiaInterfaceReading reading = {0};
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list) != 0 || list == NULL) {
        return reading;
    }
    for (struct ifaddrs *entry = list; entry != NULL; entry = entry->ifa_next) {
        if (entry->ifa_name == NULL || strcmp(entry->ifa_name, name) != 0) {
            continue;
        }
        reading.present = true;
        reading.up = (entry->ifa_flags & IFF_UP) != 0;
        reading.running = (entry->ifa_flags & IFF_RUNNING) != 0;
        if (entry->ifa_addr == NULL) {
            continue;
        }
        if (entry->ifa_addr->sa_family == AF_LINK) {
            // The link-level entry carries the interface's counters.
            if (entry->ifa_data != NULL) {
                const struct if_data *data = (const struct if_data *)entry->ifa_data;
                reading.packetsIn = data->ifi_ipackets;
                reading.packetsOut = data->ifi_opackets;
            }
        } else if (entry->ifa_addr->sa_family == AF_INET || entry->ifa_addr->sa_family == AF_INET6) {
            reading.addresses += 1;
        }
    }
    freeifaddrs(list);
    return reading;
}
