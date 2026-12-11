// gizmate-fan: the one thing Gizmate does as root. Installed once, setuid root,
// at /Library/PrivilegedHelperTools/com.gizmate.fan (sensors.setFan asks for the
// administrator password the first time). It writes the fan keys of the SMC
// and nothing else, and never below a fan's own minimum or above its maximum.
//
//   gizmate-fan read              each fan: index rpm min max mode
//   gizmate-fan set <fan> <rpm>   that fan held at rpm (clamped to its min..max)
//   gizmate-fan auto <fan>        that fan back to the Mac's own control
//   gizmate-fan reset             every fan back to the Mac's own control
#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct { unsigned char major, minor, build, reserved; unsigned short release; } SMCVersion;
typedef struct { unsigned short version, length; unsigned int cpu, gpu, memory; } SMCLimits;
typedef struct { unsigned int size, type; unsigned char attributes; } SMCKeyInfo;
typedef struct {
    unsigned int key; SMCVersion version; SMCLimits limits; SMCKeyInfo info;
    unsigned char result, status, command; unsigned int data32; unsigned char bytes[32];
} SMCParam;

static io_connect_t smc;

static unsigned int code(const char *k) { return (unsigned)k[0] << 24 | (unsigned)k[1] << 16 | (unsigned)k[2] << 8 | (unsigned)k[3]; }

static int call(SMCParam *in, SMCParam *out) {
    size_t size = sizeof(SMCParam);
    memset(out, 0, sizeof(*out));
    kern_return_t r = IOConnectCallStructMethod(smc, 2, in, sizeof(SMCParam), out, &size);
    return r == KERN_SUCCESS && out->result == 0 ? 0 : (r != KERN_SUCCESS ? r : out->result);
}

static int info(const char *key, SMCKeyInfo *found) {
    SMCParam in = {0}, out;
    in.key = code(key); in.command = 9;
    int r = call(&in, &out);
    if (r == 0) *found = out.info;
    return r;
}

static int readKey(const char *key, double *value, SMCKeyInfo *kind) {
    SMCKeyInfo i;
    if (info(key, &i) != 0 || i.size == 0 || i.size > 32) return -1;
    SMCParam in = {0}, out;
    in.key = code(key); in.info.size = i.size; in.command = 5;
    if (call(&in, &out) != 0) return -1;
    unsigned char *b = out.bytes;
    if (i.type == code("flt ")) { float f; memcpy(&f, b, 4); *value = f; }
    else if (i.type == code("fpe2")) *value = ((b[0] << 8) | b[1]) / 4.0;
    else if (i.type == code("ui8 ")) *value = b[0];
    else return -1;
    if (kind) *kind = i;
    return 0;
}

static int writeKey(const char *key, double value) {
    SMCKeyInfo i;
    if (info(key, &i) != 0) return -1;
    SMCParam in = {0}, out;
    in.key = code(key); in.info.size = i.size; in.command = 6;
    if (i.type == code("flt ")) { float f = (float)value; memcpy(in.bytes, &f, 4); }
    else if (i.type == code("fpe2")) { unsigned v = (unsigned)(value * 4); in.bytes[0] = v >> 8; in.bytes[1] = v & 0xff; }
    else if (i.type == code("ui8 ")) in.bytes[0] = (unsigned char)value;
    else return -2;
    return call(&in, &out);
}

static int fanCount(void) { double n = 0; return readKey("FNum", &n, NULL) == 0 ? (int)n : 0; }

// The mode a fan had before it was held (an M4 reads 3 under the Mac's own control, older Macs 0),
// kept by root in /var/run so "auto" puts back exactly that.
static void modeFile(int fan, char *path, size_t size) { snprintf(path, size, "/var/run/gizmate-fan.%d", fan); }

// Apple silicon takes a fan's mode only once the SMC's test key is set, and not always at the first write.
static int setMode(int fan, int forced) {
    char key[5], path[64]; snprintf(key, 5, "F%dMd", fan); modeFile(fan, path, sizeof path);
    double current = 0, unused;
    readKey(key, &current, NULL);
    int target = 0;
    if (forced) {
        if (current != 1) { FILE *f = fopen(path, "w"); if (f) { fprintf(f, "%.0f\n", current); fclose(f); } }
        if (readKey("Ftst", &unused, NULL) == 0) writeKey("Ftst", 1);
        target = 1;
    } else {
        FILE *f = fopen(path, "r");
        if (f) { if (fscanf(f, "%d", &target) != 1) target = 0; fclose(f); unlink(path); }
        if (current != 1) return 0;   // not held by us: leave it as it is
    }
    int r = -1;
    for (int attempt = 0; attempt < 40 && r != 0; attempt++) { r = writeKey(key, target); if (r != 0) usleep(50000); }
    return r;
}

static void releaseTest(void) {
    double unused;
    if (readKey("Ftst", &unused, NULL) != 0) return;
    for (int fan = 0; fan < fanCount(); fan++) {
        char key[5]; double mode = 0; snprintf(key, 5, "F%dMd", fan);
        if (readKey(key, &mode, NULL) == 0 && mode == 1) return;
    }
    writeKey("Ftst", 0);
}

int main(int argc, char **argv) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service || IOServiceOpen(service, mach_task_self(), 0, &smc) != KERN_SUCCESS) { fprintf(stderr, "no SMC\n"); return 2; }
    IOObjectRelease(service);
    if (argc >= 2 && strcmp(argv[1], "read") == 0) {
        for (int fan = 0; fan < fanCount(); fan++) {
            char k[5]; double rpm = 0, min = 0, max = 0, mode = 0;
            snprintf(k, 5, "F%dAc", fan); readKey(k, &rpm, NULL);
            snprintf(k, 5, "F%dMn", fan); readKey(k, &min, NULL);
            snprintf(k, 5, "F%dMx", fan); readKey(k, &max, NULL);
            snprintf(k, 5, "F%dMd", fan); readKey(k, &mode, NULL);
            printf("%d %.0f %.0f %.0f %.0f\n", fan, rpm, min, max, mode);
        }
        return 0;
    }
    if (argc >= 2 && strcmp(argv[1], "reset") == 0) {
        for (int fan = 0; fan < fanCount(); fan++) setMode(fan, 0);
        releaseTest();
        return 0;
    }
    if (argc < 3) { fprintf(stderr, "usage: gizmate-fan read | set <fan> <rpm> | auto <fan> | reset\n"); return 64; }
    int fan = atoi(argv[2]);
    if (fan < 0 || fan >= fanCount()) { fprintf(stderr, "no fan %d\n", fan); return 65; }
    if (strcmp(argv[1], "auto") == 0) {
        int r = setMode(fan, 0);
        releaseTest();
        if (r != 0) { fprintf(stderr, "the SMC refused (%d)\n", r); return 1; }
        return 0;
    }
    if (strcmp(argv[1], "set") == 0 && argc >= 4) {
        char k[5]; double min = 0, max = 0, rpm = atof(argv[3]);
        snprintf(k, 5, "F%dMn", fan); readKey(k, &min, NULL);
        snprintf(k, 5, "F%dMx", fan); readKey(k, &max, NULL);
        if (max <= 0) { fprintf(stderr, "fan %d has no maximum\n", fan); return 65; }
        if (rpm < min) rpm = min;
        if (rpm > max) rpm = max;
        int r = setMode(fan, 1);
        if (r == 0) { snprintf(k, 5, "F%dTg", fan); r = writeKey(k, rpm); }
        if (r != 0) { fprintf(stderr, "the SMC refused (%d)%s\n", r, geteuid() == 0 ? "" : ": not running as root"); return 1; }
        printf("%.0f\n", rpm);
        return 0;
    }
    fprintf(stderr, "usage: gizmate-fan read | set <fan> <rpm> | auto <fan> | reset\n");
    return 64;
}
