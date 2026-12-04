#include <stdio.h>
#include <string.h>
#include <time.h>
#include <sys/time.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <sys/mount.h>

static int fail;
#define CHECK(c) do { if (!(c)) { printf("check failed: %s\n", #c); fail = 1; } } while (0)

int main(void) {
    int ok = 1;
    int pagesize = 0;
    size_t l = sizeof pagesize;
    CHECK(sysctlbyname("hw.pagesize", &pagesize, &l, NULL, 0) == 0 && pagesize >= 4096);
    int ncpu = 0;
    l = sizeof ncpu;
    CHECK(sysctlbyname("hw.ncpu", &ncpu, &l, NULL, 0) == 0 && ncpu >= 1);
    long long mem = 0;
    l = sizeof mem;
    CHECK(sysctlbyname("hw.memsize", &mem, &l, NULL, 0) == 0 && mem > (256LL << 20));
    char rel[256];
    l = sizeof rel;
    CHECK(sysctlbyname("kern.osrelease", rel, &l, NULL, 0) == 0 && rel[0] != 0);

    struct statfs *mnt = NULL;
    int n = getmntinfo(&mnt, MNT_NOWAIT);
    CHECK(n > 0 && mnt != NULL && mnt[0].f_bsize > 0 && mnt[0].f_mntonname[0] == '/');

    struct rusage ru;
    memset(&ru, 0, sizeof ru);
    CHECK(getrusage(RUSAGE_SELF, &ru) == 0);
    ok &= (ru.ru_maxrss >= (512 * 1024)); /* Darwin reports bytes */

    struct timespec t1, t2;
    CHECK(clock_gettime(CLOCK_MONOTONIC, &t1) == 0);
    for (volatile int i = 0; i < 200000; i++) { }
    CHECK(clock_gettime(CLOCK_MONOTONIC, &t2) == 0);
    CHECK(t2.tv_sec > t1.tv_sec || (t2.tv_sec == t1.tv_sec && t2.tv_nsec >= t1.tv_nsec));

    struct timeval tv;
    CHECK(gettimeofday(&tv, NULL) == 0 && tv.tv_usec >= 0 && tv.tv_usec < 1000000);
    time_t now = time(NULL);
    CHECK(now > 1600000000);

    printf("abi_sysctl ok=%d pagesize=%d ncpu=%d mem=%lld mounts=%d maxrss=%ld rel=%s\n",
           !fail, pagesize, ncpu, mem, n, (long)ru.ru_maxrss, rel);
    return fail ? 1 : 0;
}
