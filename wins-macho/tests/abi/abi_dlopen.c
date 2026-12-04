#include <stdio.h>
#include <string.h>
#include <dlfcn.h>

int main(int argc, char **argv) {
    if (argc < 2) { printf("abi_dlopen ok=0 usage: <dylib>\n"); return 1; }
    void *h = dlopen(argv[1], RTLD_NOW);
    if (!h) { printf("abi_dlopen ok=0 err=%s\n", dlerror()); return 1; }
    int (*add)(int, int) = (int (*)(int, int))dlsym(h, "abi_add");
    const char *(*name)(void) = (const char *(*)(void))dlsym(h, "abi_name");
    int ok = (add != NULL && name != NULL);
    int v = add ? add(20, 22) : 0;
    Dl_info info;
    memset(&info, 0, sizeof info);
    int di = add ? dladdr((void *)add, &info) : 0;
    ok &= (v == 42);
    ok &= (name != NULL && strcmp(name(), "abi-dylib") == 0);
    ok &= (di != 0 && info.dli_fname != NULL && strstr(info.dli_fname, "libabi.dylib") != NULL);
    printf("abi_dlopen ok=%d add=%d name=%s fname=%s\n",
           ok, v, name ? name() : "?", (di && info.dli_fname) ? info.dli_fname : "?");
    dlclose(h);
    return ok ? 0 : 1;
}
