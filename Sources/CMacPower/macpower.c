#include "CMacPower.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/sysctl.h>

// =============================================================================
// IOReport (private API in /usr/lib/libIOReport.dylib)
// =============================================================================

typedef struct IOReportSubscription *IOReportSubscriptionRef;
extern CFDictionaryRef IOReportCopyChannelsInGroup(CFStringRef group, CFStringRef subgroup,
                                                   uint64_t a, uint64_t b, uint64_t c);
extern IOReportSubscriptionRef IOReportCreateSubscription(void *a, CFMutableDictionaryRef desired,
                                                          CFMutableDictionaryRef *subbed,
                                                          uint64_t channel_id, CFTypeRef b);
extern CFDictionaryRef IOReportCreateSamples(IOReportSubscriptionRef sub,
                                             CFMutableDictionaryRef subbed, CFTypeRef a);
extern CFDictionaryRef IOReportCreateSamplesDelta(CFDictionaryRef prev, CFDictionaryRef cur,
                                                  CFTypeRef a);
extern CFStringRef IOReportChannelGetChannelName(CFDictionaryRef ch);
extern CFStringRef IOReportChannelGetUnitLabel(CFDictionaryRef ch);
extern int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef ch, int32_t idx);

struct pt_ioreport {
    IOReportSubscriptionRef sub;
    CFMutableDictionaryRef channels;
    CFMutableDictionaryRef subbed;
    CFDictionaryRef last;
};

pt_ioreport *pt_ioreport_open(void) {
    CFDictionaryRef ch = IOReportCopyChannelsInGroup(CFSTR("Energy Model"), NULL, 0, 0, 0);
    if (!ch) return NULL;
    pt_ioreport *r = calloc(1, sizeof *r);
    r->channels = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, CFDictionaryGetCount(ch), ch);
    CFRelease(ch);
    r->sub = IOReportCreateSubscription(NULL, r->channels, &r->subbed, 0, NULL);
    if (!r->sub || !r->subbed) {
        pt_ioreport_close(r);
        return NULL;
    }
    r->last = IOReportCreateSamples(r->sub, r->subbed, NULL);
    if (!r->last) {
        pt_ioreport_close(r);
        return NULL;
    }
    return r;
}

static int starts_with(const char *s, const char *p) { return strncmp(s, p, strlen(p)) == 0; }
static int ends_with(const char *s, const char *suf) {
    size_t a = strlen(s), b = strlen(suf);
    return a >= b && strcmp(s + a - b, suf) == 0;
}

static double unit_scale(CFStringRef unit) {
    char u[16] = "";
    if (!unit || !CFStringGetCString(unit, u, sizeof u, kCFStringEncodingUTF8)) return 0;
    if (!strcmp(u, "mJ")) return 1e-3;
    if (!strcmp(u, "uJ")) return 1e-6;
    if (!strcmp(u, "nJ")) return 1e-9;
    return 0;
}

int pt_ioreport_sample(pt_ioreport *r, pt_energy *out) {
    memset(out, 0, sizeof *out);
    if (!r) return -1;
    CFDictionaryRef cur = IOReportCreateSamples(r->sub, r->subbed, NULL);
    if (!cur) return -1;
    CFDictionaryRef delta = IOReportCreateSamplesDelta(r->last, cur, NULL);
    CFRelease(r->last);
    r->last = cur;
    if (!delta) return -1;

    // Base / Pro / Max chips report "CPU Energy" and "GPU Energy"; Ultra chips
    // report per-die channels ("DIE_0_CPU Energy", ...). Prefer the exact total
    // when present so nothing is counted twice.
    double cpu_exact = 0, cpu_dies = 0, gpu_exact = 0, gpu_dies = 0;
    int has_cpu_exact = 0, has_gpu_exact = 0;

    CFArrayRef arr = CFDictionaryGetValue(delta, CFSTR("IOReportChannels"));
    CFIndex n = arr ? CFArrayGetCount(arr) : 0;
    for (CFIndex i = 0; i < n; i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(arr, i);
        CFStringRef cname = IOReportChannelGetChannelName(c);
        char name[96];
        if (!cname || !CFStringGetCString(cname, name, sizeof name, kCFStringEncodingUTF8)) continue;
        double scale = unit_scale(IOReportChannelGetUnitLabel(c));
        if (scale == 0) continue;
        double j = (double)IOReportSimpleGetIntegerValue(c, 0) * scale;

        if (!strcmp(name, "CPU Energy")) { cpu_exact += j; has_cpu_exact = 1; }
        else if (ends_with(name, "CPU Energy")) cpu_dies += j;
        else if (!strcmp(name, "GPU Energy")) { gpu_exact += j; has_gpu_exact = 1; }
        else if (ends_with(name, "GPU Energy")) gpu_dies += j;
        else if (starts_with(name, "ANE")) out->ane_j += j;
        else if (starts_with(name, "DRAM")) out->dram_j += j;
    }
    out->cpu_j = has_cpu_exact ? cpu_exact : cpu_dies;
    out->gpu_j = has_gpu_exact ? gpu_exact : gpu_dies;
    CFRelease(delta);
    return 0;
}

void pt_ioreport_close(pt_ioreport *r) {
    if (!r) return;
    if (r->last) CFRelease(r->last);
    if (r->subbed) CFRelease(r->subbed);
    if (r->channels) CFRelease(r->channels);
    if (r->sub) CFRelease((CFTypeRef)r->sub);
    free(r);
}

// =============================================================================
// SMC
// =============================================================================

typedef struct { char major, minor, build, reserved; uint16_t release; } smc_vers_t;
typedef struct { uint16_t version, length; uint32_t cpu, gpu, mem; } smc_plimit_t;
typedef struct { uint32_t data_size; uint32_t data_type; uint8_t data_attributes; } smc_keyinfo_t;
typedef struct {
    uint32_t key;
    smc_vers_t vers;
    smc_plimit_t plimit;
    smc_keyinfo_t info;
    uint8_t result, status, data8;
    uint32_t data32;
    uint8_t bytes[32];
} smc_param_t;  // 80 bytes, matches the kernel's SMCKeyData_t

enum { SMC_SELECTOR = 2, SMC_READ_BYTES = 5, SMC_READ_KEYINFO = 9 };

struct pt_smc { io_connect_t conn; };

pt_smc *pt_smc_open(void) {
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSMC"), &it) != KERN_SUCCESS)
        return NULL;
    io_connect_t conn = 0, fallback = 0;
    io_object_t dev;
    while ((dev = IOIteratorNext(it))) {
        io_name_t name;
        IORegistryEntryGetName(dev, name);
        io_connect_t c = 0;
        if (IOServiceOpen(dev, mach_task_self(), 0, &c) == KERN_SUCCESS) {
            if (!strcmp(name, "AppleSMCKeysEndpoint") && !conn) conn = c;
            else if (!fallback) fallback = c;
            else IOServiceClose(c);
        }
        IOObjectRelease(dev);
    }
    IOObjectRelease(it);
    if (!conn) conn = fallback;
    else if (fallback) IOServiceClose(fallback);
    if (!conn) return NULL;
    pt_smc *s = calloc(1, sizeof *s);
    s->conn = conn;
    return s;
}

static uint32_t fourcc(const char *k) {
    return ((uint32_t)k[0] << 24) | ((uint32_t)k[1] << 16) | ((uint32_t)k[2] << 8) | (uint32_t)k[3];
}

int pt_smc_read_float(pt_smc *s, const char *key, float *out) {
    if (!s || strlen(key) != 4) return -1;
    smc_param_t in = {0}, o = {0};
    size_t sz = sizeof o;
    in.key = fourcc(key);
    in.data8 = SMC_READ_KEYINFO;
    if (IOConnectCallStructMethod(s->conn, SMC_SELECTOR, &in, sizeof in, &o, &sz) != KERN_SUCCESS || o.result)
        return -1;
    if (o.info.data_type != fourcc("flt ") || o.info.data_size != 4) return -2;
    in.info.data_size = o.info.data_size;
    in.data8 = SMC_READ_BYTES;
    memset(&o, 0, sizeof o);
    sz = sizeof o;
    if (IOConnectCallStructMethod(s->conn, SMC_SELECTOR, &in, sizeof in, &o, &sz) != KERN_SUCCESS || o.result)
        return -1;
    memcpy(out, o.bytes, 4);
    return 0;
}

void pt_smc_close(pt_smc *s) {
    if (!s) return;
    IOServiceClose(s->conn);
    free(s);
}

// =============================================================================
// GPU
// =============================================================================

static int64_t dict_int(CFDictionaryRef d, CFStringRef key, int *ok) {
    CFTypeRef v = CFDictionaryGetValue(d, key);
    int64_t x = 0;
    if (v && CFGetTypeID(v) == CFNumberGetTypeID() && CFNumberGetValue(v, kCFNumberSInt64Type, &x)) {
        if (ok) *ok = 1;
        return x;
    }
    if (ok) *ok = 0;
    return 0;
}

int pt_gpu_stats(double *util_pct, int64_t *in_use_bytes) {
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) != KERN_SUCCESS)
        return -1;
    int found = 0;
    io_object_t svc;
    while (!found && (svc = IOIteratorNext(it))) {
        CFTypeRef ps = IORegistryEntryCreateCFProperty(svc, CFSTR("PerformanceStatistics"), kCFAllocatorDefault, 0);
        if (ps && CFGetTypeID(ps) == CFDictionaryGetTypeID()) {
            int ok = 0;
            int64_t u = dict_int(ps, CFSTR("Device Utilization %"), &ok);
            if (ok) {
                *util_pct = (double)u;
                *in_use_bytes = dict_int(ps, CFSTR("In use system memory"), NULL);
                found = 1;
            }
        }
        if (ps) CFRelease(ps);
        IOObjectRelease(svc);
    }
    IOObjectRelease(it);
    return found ? 0 : -1;
}

int pt_gpu_clients(pt_gpu_client *out, int max) {
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) != KERN_SUCCESS)
        return -1;
    int n = 0;
    io_object_t acc;
    while ((acc = IOIteratorNext(it))) {
        io_iterator_t ci;
        if (IORegistryEntryGetChildIterator(acc, kIOServicePlane, &ci) == KERN_SUCCESS) {
            io_object_t c;
            while ((c = IOIteratorNext(ci))) {
                CFTypeRef creator = IORegistryEntryCreateCFProperty(c, CFSTR("IOUserClientCreator"), kCFAllocatorDefault, 0);
                CFTypeRef usage = IORegistryEntryCreateCFProperty(c, CFSTR("AppUsage"), kCFAllocatorDefault, 0);
                int pid = -1;
                if (creator && CFGetTypeID(creator) == CFStringGetTypeID()) {
                    char buf[128];
                    if (CFStringGetCString(creator, buf, sizeof buf, kCFStringEncodingUTF8))
                        sscanf(buf, "pid %d", &pid);
                }
                if (pid > 0 && n < max) {
                    uint64_t total = 0;
                    if (usage && CFGetTypeID(usage) == CFArrayGetTypeID()) {
                        CFIndex k = CFArrayGetCount(usage);
                        for (CFIndex i = 0; i < k; i++) {
                            CFTypeRef d = CFArrayGetValueAtIndex(usage, i);
                            if (d && CFGetTypeID(d) == CFDictionaryGetTypeID())
                                total += (uint64_t)dict_int(d, CFSTR("accumulatedGPUTime"), NULL);
                        }
                    }
                    uint64_t id = 0;
                    IORegistryEntryGetRegistryEntryID(c, &id);
                    out[n].entry_id = id;
                    out[n].pid = pid;
                    out[n].gpu_ns = total;
                    n++;
                }
                if (creator) CFRelease(creator);
                if (usage) CFRelease(usage);
                IOObjectRelease(c);
            }
            IOObjectRelease(ci);
        }
        IOObjectRelease(acc);
    }
    IOObjectRelease(it);
    return n;
}

// =============================================================================
// Processes
// =============================================================================

static mach_timebase_info_data_t timebase(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) mach_timebase_info(&tb);
    return tb;
}

uint64_t pt_abs_to_ns(uint64_t abs) {
    mach_timebase_info_data_t tb = timebase();
    return (uint64_t)((__uint128_t)abs * tb.numer / tb.denom);
}

uint64_t pt_now_abs(void) { return mach_absolute_time(); }
uint64_t pt_now_continuous_ns(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); }

int pt_list_procs(pt_proc *out, int max) {
    static int pids[32768];
    int n = proc_listallpids(pids, sizeof pids);
    if (n <= 0) return -1;
    int k = 0;
    for (int i = 0; i < n && k < max; i++) {
        if (pids[i] <= 0) continue;
        struct rusage_info_v6 ri;
        if (proc_pid_rusage(pids[i], RUSAGE_INFO_V6, (rusage_info_t *)&ri) != 0) continue;
        out[k].pid = pids[i];
        out[k].start_abstime = ri.ri_proc_start_abstime;
        out[k].energy_nj = ri.ri_energy_nj;
        // ri_*_time are in mach absolute time units on Apple silicon.
        out[k].cpu_ns = pt_abs_to_ns(ri.ri_user_time + ri.ri_system_time);
        out[k].footprint = ri.ri_phys_footprint;
        k++;
    }
    return k;
}

int pt_proc_name(int32_t pid, char *buf, int len) {
    int r = proc_name(pid, buf, (uint32_t)len);
    if (r > 0) return r;
    // proc_name fails for some processes; fall back to the executable path.
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid, path, sizeof path) > 0) {
        const char *base = strrchr(path, '/');
        snprintf(buf, len, "%s", base ? base + 1 : path);
        return (int)strlen(buf);
    }
    return -1;
}

int pt_proc_args(int32_t pid, char *buf, int len) {
    int mib[3] = {CTL_KERN, KERN_PROCARGS2, pid};
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size < sizeof(int)) return -1;
    char *raw = malloc(size);
    if (!raw) return -1;
    if (sysctl(mib, 3, raw, &size, NULL, 0) != 0) { free(raw); return -1; }
    int argc;
    memcpy(&argc, raw, sizeof argc);
    char *p = raw + sizeof(int), *end = raw + size;
    while (p < end && *p) p++;   // exec path
    while (p < end && !*p) p++;  // padding
    int w = 0;
    for (int a = 0; a < argc && p < end; a++) {
        size_t l = strnlen(p, (size_t)(end - p));
        if (w && w < len - 1) buf[w++] = ' ';
        for (size_t i = 0; i < l && w < len - 1; i++) buf[w++] = p[i];
        p += l + 1;
    }
    buf[w < len ? w : len - 1] = 0;
    free(raw);
    return w;
}

// =============================================================================
// Host
// =============================================================================

int pt_cpu_ticks(uint64_t *busy, uint64_t *total) {
    host_cpu_load_info_data_t info;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, (host_info_t)&info, &count) != KERN_SUCCESS)
        return -1;
    uint64_t u = info.cpu_ticks[CPU_STATE_USER], s = info.cpu_ticks[CPU_STATE_SYSTEM],
             n = info.cpu_ticks[CPU_STATE_NICE], i = info.cpu_ticks[CPU_STATE_IDLE];
    *busy = u + s + n;
    *total = u + s + n + i;
    return 0;
}

int pt_mem(uint64_t *used, uint64_t *total) {
    uint64_t memsize = 0;
    size_t sz = sizeof memsize;
    sysctlbyname("hw.memsize", &memsize, &sz, NULL, 0);
    *total = memsize;
    vm_statistics64_data_t vm;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm, &count) != KERN_SUCCESS)
        return -1;
    vm_size_t page = 0;
    host_page_size(mach_host_self(), &page);
    // Activity Monitor's "Memory Used" = app memory + wired + compressed.
    uint64_t app = vm.internal_page_count > vm.purgeable_count ? vm.internal_page_count - vm.purgeable_count : 0;
    *used = (app + vm.wire_count + vm.compressor_page_count) * (uint64_t)page;
    return 0;
}

int pt_product_name(char *buf, int len) {
    io_registry_entry_t e = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product");
    if (!e) return -1;
    CFTypeRef v = IORegistryEntryCreateCFProperty(e, CFSTR("product-name"), kCFAllocatorDefault, 0);
    IOObjectRelease(e);
    if (!v) return -1;
    int r = -1;
    if (CFGetTypeID(v) == CFDataGetTypeID()) {
        CFIndex l = CFDataGetLength(v);
        if (l > len - 1) l = len - 1;
        memcpy(buf, CFDataGetBytePtr(v), (size_t)l);
        buf[l] = 0;
        r = (int)strlen(buf);
    }
    CFRelease(v);
    return r;
}
