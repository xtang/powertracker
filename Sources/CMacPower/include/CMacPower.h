#ifndef CMACPOWER_H
#define CMACPOWER_H

#include <stdint.h>

// ---- IOReport "Energy Model" counters (no root needed) ----------------------
typedef struct pt_ioreport pt_ioreport;

typedef struct {
    double cpu_j;   // energy over the interval, joules
    double gpu_j;
    double ane_j;
    double dram_j;
} pt_energy;

pt_ioreport *pt_ioreport_open(void);
// Energy since the previous call (or since open). Returns 0 on success.
int pt_ioreport_sample(pt_ioreport *r, pt_energy *out);
void pt_ioreport_close(pt_ioreport *r);

// ---- SMC (system total power lives in key "PSTR") ---------------------------
typedef struct pt_smc pt_smc;

pt_smc *pt_smc_open(void);
// Reads a 4-char key of type "flt ". Returns 0 on success.
int pt_smc_read_float(pt_smc *s, const char *key, float *out);
void pt_smc_close(pt_smc *s);

// ---- GPU ---------------------------------------------------------------------
// Device utilization (0-100) and driver "in use" memory from IOAccelerator.
int pt_gpu_stats(double *util_pct, int64_t *in_use_bytes);

typedef struct {
    uint64_t entry_id;  // IORegistry id of the user client (unique per client)
    int32_t pid;        // creating process
    uint64_t gpu_ns;    // accumulated GPU time of this client
} pt_gpu_client;

// Lists every Metal user client with its owner pid and accumulated GPU time.
// Returns the number written (<= max), or -1.
int pt_gpu_clients(pt_gpu_client *out, int max);

// ---- Processes ---------------------------------------------------------------
typedef struct {
    int32_t pid;
    uint64_t start_abstime;  // mach_absolute_time at process start (identity)
    uint64_t energy_nj;      // kernel's CPU energy estimate for the process
    uint64_t cpu_ns;         // user + system CPU time
    uint64_t footprint;      // physical footprint, bytes
} pt_proc;

// rusage for every process we're allowed to read. Returns the count, or -1.
int pt_list_procs(pt_proc *out, int max);
int pt_proc_name(int32_t pid, char *buf, int len);
// argv joined by single spaces (argv[0] included). Returns length, or -1.
int pt_proc_args(int32_t pid, char *buf, int len);

// ---- Host --------------------------------------------------------------------
int pt_cpu_ticks(uint64_t *busy, uint64_t *total);
int pt_mem(uint64_t *used, uint64_t *total);
uint64_t pt_abs_to_ns(uint64_t abs);
uint64_t pt_now_abs(void);         // mach_absolute_time
uint64_t pt_now_continuous_ns(void);  // monotonic, includes sleep
// "Mac Studio (2023)" etc. Returns length, or -1.
int pt_product_name(char *buf, int len);

#endif
