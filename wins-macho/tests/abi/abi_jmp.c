#include <stdio.h>
#include <setjmp.h>

static jmp_buf jb;
static int depth;

static void jump(int v) {
    depth++;
    longjmp(jb, v);
}

int main(void) {
    int ok = 1;
    int r = setjmp(jb);
    if (r == 0) { jump(7); ok = 0; }
    else ok &= (r == 7 && depth == 1);

    r = setjmp(jb);
    if (r == 0) longjmp(jb, 0);
    ok &= (r == 1);

    sigjmp_buf sj;
    int s = sigsetjmp(sj, 0);
    if (s == 0) siglongjmp(sj, 42);
    ok &= (s == 42);
    ok &= (sizeof(jmp_buf) == 148);

    printf("abi_jmp ok=%d ret=%d sigret=%d jmpsize=%zu\n", ok, r, s, sizeof(jmp_buf));
    return ok ? 0 : 1;
}
