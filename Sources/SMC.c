#include "SMC.h"
#include <IOKit/IOKitLib.h>
#include <string.h>

// AppleSMC user client, selector 2. Keep all ABI details in this file.
typedef struct {
    uint32_t key;
    uint8_t version[6];
    uint32_t powerLimits[4];
    struct {
        uint32_t size;
        uint32_t type;
        uint8_t attributes;
    } info;
    uint8_t result, status, command;
    uint32_t index;
    uint8_t data[32];
} Packet;
_Static_assert(sizeof(Packet) == 80 && offsetof(Packet, data) == 48, "AppleSMC ABI");

int32_t smc_open(uint32_t *connection) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return kIOReturnNotFound;
    kern_return_t result = IOServiceOpen(service, mach_task_self(), 0, connection);
    IOObjectRelease(service);
    return result;
}

void smc_close(uint32_t connection) {
    IOServiceClose(connection);
}

static int32_t call(uint32_t connection, const Packet *request, Packet *reply) {
    size_t n = sizeof(*reply);
    kern_return_t result = IOConnectCallStructMethod(connection, 2, request, sizeof(*request), reply, &n);
    if (result != KERN_SUCCESS) return result;
    if (n != sizeof(*reply)) return kIOReturnUnderrun;
    return reply->result;
}

static int32_t describe(uint32_t connection, const char *key, Packet *request) {
    if (strlen(key) != 4) return kIOReturnBadArgument;
    for (int i = 0; i < 4; ++i) request->key = (request->key << 8) | (uint8_t)key[i];
    request->command = 9;
    Packet reply = {0};
    int32_t result = call(connection, request, &reply);
    if (result) return result;
    if (!reply.info.size || reply.info.size > sizeof(reply.data)) return kIOReturnBadArgument;
    request->info = reply.info;
    return 0;
}

int32_t smc_read(uint32_t connection, const char *key, SMCValue *value) {
    Packet request = {0}, reply = {0};
    int32_t result = describe(connection, key, &request);
    if (result) return result;
    request.command = 5;
    result = call(connection, &request, &reply);
    if (result) return result;
    value->type = request.info.type;
    value->size = request.info.size;
    memcpy(value->data, reply.data, value->size);
    return 0;
}

#ifdef CONTROL
#include <math.h>
#include <signal.h>

// No arbitrary SMC writes. Only mode bits and the firmware's own maximum.
static int32_t writeValue(uint32_t connection, const char *key, uint32_t type,
                          const void *data, uint32_t size) {
    Packet request = {0}, reply = {0};
    int32_t result = describe(connection, key, &request);
    if (result) return result;
    if (request.info.type != type || request.info.size != size) return kIOReturnBadArgument;
    request.command = 6;
    memcpy(request.data, data, size);
    return call(connection, &request, &reply);
}

int32_t smc_flag(uint32_t connection, const char *key, uint8_t value) {
    if (value > 1 || (strcmp(key, "Ftst") && strcmp(key, "F0Md") && strcmp(key, "F1Md")))
        return kIOReturnBadArgument;
    return writeValue(connection, key, 0x75693820, &value, 1); // ui8
}

int32_t smc_maximum(uint32_t connection, uint8_t fan) {
    if (fan > 1) return kIOReturnBadArgument;
    SMCValue value = {0};
    int32_t result = smc_read(connection, fan ? "F1Mx" : "F0Mx", &value);
    if (result) return result;
    float rpm;
    memcpy(&rpm, value.data, sizeof(rpm));
    if (value.type != 0x666c7420 || value.size != 4 || !isfinite(rpm) || rpm < 1000 || rpm > 10000)
        return kIOReturnBadArgument;
    return writeValue(connection, fan ? "F1Tg" : "F0Tg", value.type, value.data, value.size);
}

// Do no I/O in a signal handler. The normal control loop owns cleanup.
static volatile sig_atomic_t stopped = 0;
static void request_stop(int sig) { (void)sig; stopped = 1; }
void observe_signals(void) {
    signal(SIGINT, request_stop);
    signal(SIGTERM, request_stop);
    signal(SIGHUP, request_stop);
    signal(SIGPIPE, SIG_IGN);
}
int stop_requested(void) { return stopped != 0; }
#endif
