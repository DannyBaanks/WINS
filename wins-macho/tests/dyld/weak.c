#include <stdio.h>
extern int optional_fn(int) __attribute__((weak_import));
int main(void) {
    printf("weak=%d\n", optional_fn ? optional_fn(5) : -1);
    return 0;
}
