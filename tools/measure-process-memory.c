/* Sample a local test process's resident memory and address-space gaps. */
#include <mach/mach.h>
#include <mach/vm_region.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/time.h>
#include <unistd.h>

static int sample(mach_port_t task) {
    task_basic_info_data_t basic;
    mach_msg_type_number_t count = TASK_BASIC_INFO_COUNT;
    if (task_info(task, TASK_BASIC_INFO, (task_info_t)&basic, &count) != KERN_SUCCESS) {
        return 1;
    }

    vm_address_t address = 0;
    uint64_t previousEnd = 0;
    uint64_t totalFree = 0;
    uint64_t largestGap = 0;
    // Use the same top-level map walk as Venetium's pressure monitor.
    for (;;) {
        vm_size_t size = 0;
        natural_t depth = 0;
        vm_region_submap_info_data_64_t region;
        count = VM_REGION_SUBMAP_INFO_COUNT_64;
        kern_return_t result = vm_region_recurse_64(
            task, &address, &size, &depth, (vm_region_recurse_info_t)&region, &count);
        if (result == KERN_INVALID_ADDRESS) {
            break;
        }
        if (result != KERN_SUCCESS) {
            fprintf(stderr, "vm_region_recurse_64 failed: %s (%d)\n",
                    mach_error_string(result), result);
            return 1;
        }
        if (address > previousEnd) {
            uint64_t gap = address - previousEnd;
            totalFree += gap;
            if (gap > largestGap) {
                largestGap = gap;
            }
        }
        previousEnd = (uint64_t)address + size;
        if (size == 0 || previousEnd > UINT32_MAX) {
            break;
        }
        address = (vm_address_t)previousEnd;
    }

    struct timeval now;
    gettimeofday(&now, NULL);
    printf("%lld.%03ld,%llu,%llu,%llu\n", (long long)now.tv_sec,
           (long)now.tv_usec / 1000, (unsigned long long)basic.resident_size,
           (unsigned long long)totalFree, (unsigned long long)largestGap);
    fflush(stdout);
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "usage: %s PID SAMPLES (one every two seconds)\n", argv[0]);
        return 2;
    }
    char *end;
    errno = 0;
    long pid = strtol(argv[1], &end, 10);
    if (errno == ERANGE || *end || pid <= 0 || pid > INT32_MAX) {
        return 2;
    }
    long samples = strtol(argv[2], &end, 10);
    if (*end || samples <= 0 || samples > 600) {
        return 2;
    }
    mach_port_t task;
    kern_return_t error = task_for_pid(mach_task_self(), (pid_t)pid, &task);
    if (error != KERN_SUCCESS) {
        fprintf(stderr, "task_for_pid failed: %s (%d)\n", mach_error_string(error), error);
        return 1;
    }
    puts("epoch_seconds,resident_bytes,total_free_va_bytes,largest_gap_bytes");
    for (long i = 0; i < samples; i++) {
        if (sample(task)) {
            return 1;
        }
        if (i + 1 < samples) {
            sleep(2);
        }
    }
    mach_port_deallocate(mach_task_self(), task);
    return 0;
}
