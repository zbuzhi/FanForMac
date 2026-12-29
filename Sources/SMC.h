#pragma once
#include <stdint.h>

typedef struct {
    uint32_t type;
    uint32_t size;
    uint8_t data[32];
} SMCValue;

int32_t smc_open(uint32_t *connection);
void smc_close(uint32_t connection);
int32_t smc_read(uint32_t connection, const char *key, SMCValue *value);

#ifdef CONTROL
int32_t smc_flag(uint32_t connection, const char *key, uint8_t value);
int32_t smc_maximum(uint32_t connection, uint8_t fan);
void observe_signals(void);
int stop_requested(void);
#else
typedef struct {
    uint32_t user, system, idle, nice;
} CPUTicks;
int cpu_ticks(CPUTicks *out);
uint64_t memory_used(void);
int64_t swap_used(void);
int pressure_level(void);
typedef struct {
    int32_t pid;
    uint64_t start, ticks, footprint;
} ProcessUsage;
int process_usage(ProcessUsage *out, int capacity);
int process_label(int32_t pid, char *out, uint32_t size);
typedef struct {
    uint32_t index;
    uint64_t received, sent;
} LinkBytes;
int network_counters(LinkBytes *out, int capacity);
#endif
