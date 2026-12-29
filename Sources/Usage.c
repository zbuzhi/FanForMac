#include "SMC.h"
#include <mach/mach.h>

int cpu_ticks(CPUTicks *out) {
    host_cpu_load_info_data_t info = {0};
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    host_t host = mach_host_self();
    kern_return_t result = host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&info, &count);
    mach_port_deallocate(mach_task_self(), host);
    if (result != KERN_SUCCESS) return 0;
    *out = (CPUTicks){info.cpu_ticks[CPU_STATE_USER], info.cpu_ticks[CPU_STATE_SYSTEM],
                      info.cpu_ticks[CPU_STATE_IDLE], info.cpu_ticks[CPU_STATE_NICE]};
    return 1;
}

uint64_t memory_used(void) {
    vm_statistics64_data_t vm = {0};
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    host_t host = mach_host_self();
    kern_return_t result = host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &count);
    mach_port_deallocate(mach_task_self(), host);
    if (result != KERN_SUCCESS) return 0;
    // Approximate app + wired + compressed memory, excluding reclaimable pages.
    uint64_t app = vm.internal_page_count > vm.purgeable_count ? vm.internal_page_count - vm.purgeable_count : 0;
    return (app + vm.wire_count + vm.compressor_page_count) * vm_kernel_page_size;
}

#include <sys/sysctl.h>
#include <sys/socket.h>
#include <net/if.h>
#include <net/if_mib.h>
#include <string.h>

int64_t swap_used(void) {
    struct xsw_usage usage;
    size_t n = sizeof(usage);
    if (sysctlbyname("vm.swapusage", &usage, &n, NULL, 0) != 0) return -1;
    return (int64_t)usage.xsu_used;
}

// Count link-layer en* devices only. Counting utun/bridge alongside the
// underlying interfaces would charge VPN and bridged traffic twice.
int network_counters(LinkBytes *out, int capacity) {
    struct if_nameindex *list = if_nameindex();
    if (!list) return -1;
    int count = 0;
    for (struct if_nameindex *it = list; it->if_index && count < capacity; ++it) {
        if (strncmp(it->if_name, "en", 2)) continue;
        int mib[] = {CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, (int)it->if_index, IFDATA_GENERAL};
        struct ifmibdata info;
        size_t n = sizeof(info);
        if (sysctl(mib, 6, &info, &n, NULL, 0) != 0 || n < sizeof(info)) continue;
        if (!(info.ifmd_flags & IFF_UP) || !(info.ifmd_flags & IFF_RUNNING)) continue;
        out[count++] = (LinkBytes){it->if_index, info.ifmd_data.ifi_ibytes, info.ifmd_data.ifi_obytes};
    }
    if_freenameindex(list);
    return count;
}

#include <libproc.h>
#include <stdlib.h>

int pressure_level(void) {
    int level = 0;
    size_t n = sizeof(level);
    return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &n, NULL, 0) == 0 ? level : 0;
}

// Only aggregate resource counters are collected. Names are resolved separately
// for the visible rows. No process arguments, paths or open files are read.
int process_usage(ProcessUsage *out, int capacity) {
    if (!out) return proc_listallpids(NULL, 0);
    if (capacity <= 0 || capacity > 65536) return -1;
    pid_t *pids = calloc((size_t)capacity, sizeof(pid_t));
    if (!pids) return -1;
    int n = proc_listallpids(pids, (int)(capacity * sizeof(pid_t)));
    int count = 0;
    for (int i = 0; i < n && i < capacity; i++) {
        struct rusage_info_v2 info = {0};
        if (pids[i] <= 0 || proc_pid_rusage(pids[i], RUSAGE_INFO_V2, (rusage_info_t *)&info) != 0) continue;
        out[count++] = (ProcessUsage){pids[i], info.ri_proc_start_abstime,
                                    info.ri_user_time + info.ri_system_time, info.ri_phys_footprint};
    }
    free(pids);
    return count;
}

int process_label(int32_t pid, char *out, uint32_t size) {
    return proc_name(pid, out, size);
}
